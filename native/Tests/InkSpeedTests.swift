import SwiftData
import XCTest

/// Lane w1-ink (audit S14): what a stroke, a lift and a pause in the drawing box do on the main thread. His iPad's
/// timing log had 1,246 felt stalls in the box in five days ("I write and it adds it like 3-4 second later",
/// 2026-11-05). Each rule here keeps whole-page work off a stroke without changing what is saved.
@MainActor final class InkSpeedTests: XCTestCase {

    // MARK: Room for one stroke

    /// A deterministic generator, so a failing case can be found again.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    /// The whole page's rule (what the iPad asked at every change before lane w1-ink): the page's lowest outline,
    /// and the lowest own point among the strokes whose outline reaches past the foot.
    private func wholePage(pageFoot: Double, pageOwnPastFoot: Double?, strokeLowest: Double, strokeOwn: Double?, height: Int) -> Int {
        let own = [pageOwnPastFoot, strokeOwn].compactMap { $0 }.max()
        return DrawingFormat.room(below: max(pageFoot, strokeLowest), was: pageFoot, own: own, height: height)
    }

    /// One stroke written reads that stroke alone (`DrawingFormat.roomAfterAppend`), and asks for the same room
    /// as the whole page did, on every page that had room for what was on it already: random pages of every
    /// height, strokes anywhere from the top to past the foot, fine and wide.
    func testRoomAfterOneStrokeMatchesTheWholePage() {
        var random = Seeded(state: 0x5EED)
        for n in 0..<5000 {
            let height = [1000, 3000, 6000, 12_000, 24_000].randomElement(using: &random)!
            let h = Double(height)
            // The page's ink: its outline's foot (a wide stroke's can be past the page's foot), and, when an outline
            // is past the foot, the lowest own point there, which the page already had room for.
            let pageFoot = Double.random(in: 0...(h + 6), using: &random)
            let pageOwn: Double? = pageFoot > h ? Double.random(in: max(0, h - 40)...(h - 0.1), using: &random) : nil
            // The stroke: its outline's foot anywhere, its own lowest point up to half a wide pen above it.
            let strokeLowest = Double.random(in: 0...(h + 300), using: &random)
            let strokeOwn: Double? = strokeLowest > h ? strokeLowest - Double.random(in: 0...12, using: &random) : nil
            let whole = wholePage(pageFoot: pageFoot, pageOwnPastFoot: pageOwn, strokeLowest: strokeLowest, strokeOwn: strokeOwn, height: height)
            let one = DrawingFormat.roomAfterAppend(strokeLowest: strokeLowest, strokeOwn: strokeOwn, was: pageFoot, height: height)
            XCTAssertEqual(one, whole, "case \(n): height \(height), page foot \(pageFoot), stroke \(strokeLowest) own \(String(describing: strokeOwn))")
        }
    }

    /// Lane tall-pages' cases, by what the page does: a stroke at the top of a full page doesn't grow it; a fine
    /// stroke dipping below the foot under a wide one gets room; one that ends exactly on the foot gets none.
    func testRoomAfterOneStrokeKeepsTallPagesRules() {
        // A full 6000 page: a wide stroke's outline is drawn to 6002 already.
        XCTAssertEqual(DrawingFormat.roomAfterAppend(strokeLowest: 120, strokeOwn: nil, was: 6002, height: 6000), 6000)
        XCTAssertEqual(DrawingFormat.roomAfterAppend(strokeLowest: 6001, strokeOwn: 6000.5, was: 6002, height: 6000), 6300)
        XCTAssertEqual(DrawingFormat.roomAfterAppend(strokeLowest: 6001.5, strokeOwn: 6000.04, was: 6002, height: 6000), 6000,
                       "kept to a tenth, 6000.04 is on the foot")
        // Writing near the foot of a page with room below grows it, as before.
        XCTAssertEqual(DrawingFormat.roomAfterAppend(strokeLowest: 2980, strokeOwn: nil, was: 2500, height: 3000), 3200)
        XCTAssertEqual(DrawingFormat.roomAfterAppend(strokeLowest: 2980, strokeOwn: nil, was: 2980, height: 3000), 3000,
                       "ink put back where it was is not ink moved down")
    }

    // MARK: A save waits for the stroke under way

    /// The leaf's save by itself waits while a stroke is under way (a save in the middle of a stroke held its own
    /// ink back), never more than `leafSaveWaitMost` for it; a lasso move or a moving page waits as before.
    func testALeafSaveWaitsForTheStrokeUnderWayAndNoLonger() {
        func waits(lasso: Bool = false, page: Bool = false, stroke: Bool = false, waited: TimeInterval = 0) -> Bool {
            DrawingSaving.leafSaveWaits(lassoMoving: lasso, pageMoving: page, strokeUnderWay: stroke, waited: waited)
        }
        XCTAssertFalse(waits(), "nothing under way: the save goes")
        XCTAssertTrue(waits(stroke: true))
        XCTAssertTrue(waits(stroke: true, waited: DrawingSaving.leafSaveWaitMost - 0.25))
        XCTAssertFalse(waits(stroke: true, waited: DrawingSaving.leafSaveWaitMost), "a stuck touch doesn't hold the save forever")
        XCTAssertEqual(DrawingSaving.leafSaveWaitMost, 10)
        XCTAssertTrue(waits(lasso: true, waited: 60), "a lasso's strokes are off the canvas until put down, however long")
        XCTAssertTrue(waits(page: true, waited: 60))
    }

    // MARK: What's shown takes the last comparison

    /// Done or Close and the save status take the last comparison of the page (made off the main thread by a
    /// recovery copy or a lift's save), or "writing" once the page has changed since. They never read the page.
    func testWhatsShownTakesTheLastComparisonAndNeverReadsThePage() {
        let c = DrawingController()
        let initial = DrawingData(width: 1000, height: 3000, paper: "plain", strokes: [])
        func shown(_ height: Int = 3000) -> Bool { c.shownInkDiffers(width: 1000, height: height, paper: "plain", initial: initial) }
        let reads = ReaderWork.count(of: "pageStrokeReads")
        XCTAssertFalse(shown(), "not loaded: nothing to keep")
        c.checkedInk(false, at: c.changes)  // the canvas loaded: its page is its own baseline
        XCTAssertFalse(shown())
        c.changes += 1
        XCTAssertTrue(shown(), "a stroke since the last comparison: ink to keep")
        c.checkedInk(false, at: c.changes)
        XCTAssertFalse(shown(), "the copy found the page as the study has it (written and erased again)")
        c.checkedInk(true, at: c.changes - 1)
        XCTAssertFalse(shown(), "an older comparison finishing late is let go")
        c.checkedInk(true, at: c.changes)
        XCTAssertTrue(shown())
        c.saved(DrawingData(width: 1000, height: 3000, paper: "plain", strokes: []))
        XCTAssertFalse(shown(), "saved: what's on the page is what the study holds")
        XCTAssertTrue(shown(3100), "another page size is a change to keep")
        c.questions = [QuestionMark(id: "m", rect: CGRect(x: 10, y: 10, width: 40, height: 20))]
        XCTAssertTrue(shown(), "a new mark is a change to keep")
        XCTAssertEqual(ReaderWork.count(of: "pageStrokeReads"), reads, "nothing shown read the page")
    }

    // MARK: A save asks only what the page has

    /// A save of a page with no marks asks the study for no leases (they read every mark in the study); a page
    /// with a mark still does, and keeps it.
    func testASaveOfAPageWithoutMarksAsksNoLeases() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext,
                             defaults: UserDefaults(suiteName: "wol-ink-speed-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        let sermon = try XCTUnwrap(model.startNewSermon())
        let controller = DrawingController()
        model.activeDrawing = controller
        func stroke(_ x: Double, _ y: Double) -> DrawingData.Stroke {
            DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[x, y, 0.5], [x + 40, y + 10, 0.7]])
        }
        var strokes = [stroke(100, 200)]
        let leases = ReaderWork.count(of: "leafLeaseReads")
        for n in 0..<3 {
            strokes.append(stroke(100, 300 + Double(n) * 80))
            XCTAssertTrue(model.keepLeafDrawing(DrawingData(height: 3000, paper: "plain", strokes: strokes), close: false), model.problem ?? "")
        }
        XCTAssertEqual(ReaderWork.count(of: "leafLeaseReads") - leases, 0, "no marks, no leases asked")
        let leaf = try XCTUnwrap(model.actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let page = try XCTUnwrap(model.drawing?.pageUID)
        XCTAssertEqual(model.actions.leafPages(leaf).first { $0.0 == page }?.1.strokes.count, 4, "every stroke kept")
        controller.questions = [QuestionMark(id: "kept", rect: CGRect(x: 80, y: 180, width: 110, height: 60))]
        strokes.append(stroke(400, 900))
        XCTAssertTrue(model.keepLeafDrawing(DrawingData(height: 3000, paper: "plain", strokes: strokes), close: false), model.problem ?? "")
        XCTAssertEqual(ReaderWork.count(of: "leafLeaseReads") - leases, 1, "a page with a mark reads its leases")
        XCTAssertEqual(model.actions.leafQuestionMarks(leaf, page: page).map(\.id), ["kept"])
        _ = container
    }
    // MARK: Matching a page's pieces without hashing every body

    /// The match as it was before lane w1-ink, keyed on `kind + "|" + body` strings.
    private func referenceMatch(_ wanted: [WritingElement], among available: [WritingElement]) -> [WritingElement] {
        var exact: [String: [Int]] = [:], rounded: [String: [Int]] = [:]
        for i in available.indices.reversed() {
            exact[available[i].kind + "|" + available[i].body, default: []].append(i)
            rounded[WritingLeaves.canvasKey(available[i]), default: []].append(i)
        }
        var used = Set<Int>(), matched = [WritingElement?](repeating: nil, count: wanted.count)
        for i in wanted.indices {
            if let index = exact[wanted[i].kind + "|" + wanted[i].body]?.popLast() { used.insert(index); matched[i] = available[index] }
        }
        for i in wanted.indices where matched[i] == nil {
            let key = WritingLeaves.canvasKey(wanted[i])
            while let index = rounded[key]?.popLast() {
                if used.insert(index).inserted { matched[i] = available[index]; break }
            }
        }
        return wanted.indices.map { matched[$0] ?? wanted[$0] }
    }

    /// A page like his fullest: `count` strokes of about 60 points each, every body a few kilobytes.
    private func fullPage(_ count: Int, seed: UInt64) -> DrawingData {
        var random = Seeded(state: seed)
        let strokes = (0..<count).map { n -> DrawingData.Stroke in
            let y = 40 + Double(n % 120) * 48, x = 60 + Double(n / 120) * 220
            // Kept to a tenth, as a saved stroke is (DrawingFormat.checked).
            let points = (0..<60).map { k in [((x + Double(k) * 3 + Double.random(in: 0...1, using: &random)) * 10).rounded() / 10,
                                              ((y + Double.random(in: -6...6, using: &random)) * 10).rounded() / 10, 0.5] }
            return DrawingData.Stroke(tool: "pen", color: "ink", size: 3, points: points)
        }
        return DrawingData(height: 6000, paper: "plain", strokes: strokes)
    }

    /// The faster match finds exactly what the old one found: the same saved piece for each piece on the canvas,
    /// by body, then by its canvas form (conversion noise), each saved piece once, duplicates in order, and a new
    /// stroke kept as new. Pinned against the old algorithm (it passes on the old code by construction).
    func testMatchingAPageFindsWhatTheOldMatchFound() {
        let page = fullPage(240, seed: 7)
        let saved = WritingLeaves.elements(page)
        var canvas = page
        // Conversion noise: a few strokes come back from the canvas a hundredth off (same canvas form, other body).
        for i in stride(from: 3, to: canvas.strokes.count, by: 17) {
            canvas.strokes[i].points = canvas.strokes[i].points.map { [$0[0] + 0.01, $0[1], $0[2]] }
        }
        // Two copies of one stroke (a duplicate), one stroke gone, a new one written.
        canvas.strokes.append(canvas.strokes[10])
        canvas.strokes.remove(at: 50)
        canvas.strokes.append(DrawingData.Stroke(tool: "pen", color: "red", size: 5, points: [[10, 10, 0.5], [90, 20, 0.6]]))
        let wanted = WritingLeaves.elements(canvas)
        let now = WritingLeaves.matchingCanvas(wanted, among: saved)
        let before = referenceMatch(wanted, among: saved)
        XCTAssertEqual(now.map(\.id), before.map(\.id))
        XCTAssertEqual(now.map(\.body), before.map(\.body))
        XCTAssertEqual(Set(now.map(\.id)).intersection(saved.map(\.id)).count, 239, "every saved stroke still on the page keeps its piece")
        XCTAssertEqual(now.last?.id, wanted.last?.id, "a new stroke stays new")
        // Same-length bodies that share the sampled bytes are still told apart.
        let a = String(repeating: "a", count: 200) + "x" + String(repeating: "a", count: 200)
        let b = String(repeating: "a", count: 200) + "y" + String(repeating: "a", count: 200)
        XCTAssertNotEqual(BodyKey("stroke", a), BodyKey("stroke", b))
        XCTAssertEqual(BodyKey("stroke", a), BodyKey("stroke", String(a)))
        XCTAssertNotEqual(BodyKey("stroke", a), BodyKey("text", a))
        XCTAssertEqual(WritingLeaves.matchingCanvas([WritingElement(id: "n", kind: "stroke", body: b)],
                                                   among: [WritingElement(id: "s", kind: "stroke", body: a)]).map(\.id), ["n"])
    }

    /// A whole page back from PencilKit with its conversion noise, so no stroke matches exactly and all of them are
    /// matched by their canvas forms, worked out side by side (lane ipad-2x): the same piece for each as the old match
    /// found, twins and two that round alike among them.
    func testAWholeNoisyPageKeepsThePiecesTheOldMatchFound() {
        func noisy(_ s: DrawingData.Stroke, _ by: Double) -> DrawingData.Stroke {
            var s = s
            s.points = s.points.map { [$0[0] + by, $0[1] + by, $0[2]] }
            return s
        }
        var page = fullPage(300, seed: 29)
        page.strokes.append(page.strokes[7])
        page.strokes.append(noisy(page.strokes[12], 0.02))
        let saved = WritingLeaves.elements(page)
        var canvas = page
        canvas.strokes = canvas.strokes.map { noisy($0, 0.01) }
        canvas.strokes.remove(at: 40)
        canvas.strokes.append(fullPage(1, seed: 31).strokes[0])
        let wanted = WritingLeaves.elements(canvas)
        WritingBodies.forget()
        let batches = ReaderWork.counts["bodiesSideBySide", default: 0]
        let now = WritingLeaves.matchingCanvas(wanted, among: saved)
        XCTAssertEqual(ReaderWork.counts["bodiesSideBySide", default: 0], batches + 2, "the saved page's forms, then the canvas's")
        WritingBodies.forget()  // or the old match would read the batch's own
        let before = referenceMatch(wanted, among: saved)
        XCTAssertEqual(now.map(\.id), before.map(\.id))
        XCTAssertEqual(now.map(\.body), before.map(\.body))
        XCTAssertEqual(Set(now.map(\.id)).intersection(saved.map(\.id)).count, 301, "every saved stroke still on the page keeps its piece")
        XCTAssertEqual(now.last?.id, wanted.last?.id, "a new stroke stays new")
    }

    /// A save matches the page's pieces three times; on a page of 450 strokes the old match hashed every body
    /// whole each time (about 19 ms of a 35 ms save on the iPad simulator). The match now takes well under half
    /// the old one's time on the same page (it fails on the old code, where they are the same).
    func testMatchingAFullPageTakesUnderHalfTheOldMatchsTime() {
        let page = fullPage(450, seed: 11)
        let saved = WritingLeaves.elements(page)
        let wanted = WritingLeaves.elements(page)
        _ = WritingLeaves.matchingCanvas(wanted, among: saved)  // the canvas forms worked out once, as a save finds them
        _ = referenceMatch(wanted, among: saved)
        func time(_ body: () -> Void) -> Double {
            var best = Double.infinity
            for _ in 0..<7 {
                let began = DispatchTime.now().uptimeNanoseconds
                body()
                best = min(best, Double(DispatchTime.now().uptimeNanoseconds - began) / 1e9)
            }
            return best
        }
        let old = time { _ = referenceMatch(wanted, among: saved) }
        let now = time { _ = WritingLeaves.matchingCanvas(wanted, among: saved) }
        print("INK match of 450 strokes: old \(String(format: "%.2f", old * 1000)) ms, now \(String(format: "%.2f", now * 1000)) ms")
        XCTAssertLessThan(now, old * 0.5, "old \(old) s, now \(now) s")
    }
}
