#if DEBUG && os(macOS)
import AppKit
import SwiftUI

/// Debug steps for dragging tabs with a real mouse in the Mac window (decision 118's tiles). Events
/// posted inside the app don't do: in the title bar's height (where the strips are) the window
/// server decides between a click and a move of the window, so only real input shows what a hand
/// gets. `native/tools/mac-drag.swift` makes that input, onto this copy's window only.
///   macwait=<seconds>   the window in front; its pid, the tiles' place and each tab's face in
///                       screen points (top-left origin, as CGEvent has them) in WOL_DRAG_OUT/faces.txt;
///                       then a wait for the drag, and what the tiles hold after in drag.txt
///   macquit             put back preferences and quit
///   dragshow=<tab>:<x>:<y>  that tab held mid-drag at a point of the tiles' space (a picture's)
extension DebugScene {
    /// Every view of a kind under `root`, depth first.
    static func views<T: NSView>(_ kind: T.Type, in root: NSView?) -> [T] {
        guard let root else { return [] }
        var found: [T] = (root as? T).map { [$0] } ?? []
        for view in root.subviews { found += views(kind, in: view) }
        return found
    }

    /// `macpen`: a stroke with the Pen in the Bible's writing margin, sent as AppKit sends a mouse's
    /// (events through the window, so the hit tests decide who takes it: the glosses and the margin's
    /// typing step aside for the Pen, lane Write on the Bible), then what the page holds, in
    /// WOL_DRAG_OUT/drag.txt. Works on a locked Mac (no pointer moves); the strips' band still needs
    /// real input (mac-drag.swift).
    static func macPen(_ model: AppModel) async {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["WOL_DRAG_OUT"] ?? NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func note(_ line: String) {
            let file = dir.appending(path: "drag.txt")
            let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            try? (old + "macpen: " + line + "\n").write(to: file, atomically: true, encoding: .utf8)
        }
        // As the head's Pen does: ink goes on NASB95's words, so another Bible's page turns to it.
        if model.showsOtherBible { model.toNasbForInk() }
        if !model.scriptureInk.active { model.setInking(true) }
        try? await Task.sleep(for: .seconds(3))
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) && $0.frame.width > 400 }),
              let writing = views(PageWritingLayer.self, in: window.contentView).first else { return note("no window or page") }
        guard let lane = writing.targets()?.lane else {
            let spec = writing.spec
            return note("no writing margin (pen \(model.scriptureInk.active), chapter \(model.chapter.map { "\($0.book) \($0.chapter)" } ?? "none"), "
                        + "spec \(spec == nil ? "none" : "lane \(spec!.lane) width \(spec!.laneWidth) editable \(spec!.editable)"), "
                        + "window \(window.frame.size), layers \(views(PageWritingLayer.self, in: window.contentView).count), "
                        + "page \(writing.frame.size), tiles \(model.tiles.tiles.count), other Bible \(model.showsOtherBible))")
        }
        let shown = lane.intersection(writing.visibleRect)
        guard shown.height > 120 else { return note("the margin isn't on screen: \(shown)") }
        let before = model.pageWritingBlocks()
        let start = CGPoint(x: shown.minX + 14, y: shown.minY + 90)
        let hit = window.contentView?.hitTest(writing.convert(start, to: nil))
        func send(_ type: NSEvent.EventType, _ p: CGPoint) {
            guard let e = NSEvent.mouseEvent(with: type, location: writing.convert(p, to: nil), modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            window.sendEvent(e)
        }
        send(.leftMouseDown, start)
        var end = start
        for i in 1...24 {
            end = CGPoint(x: start.x + CGFloat(i) * 4, y: start.y + (i % 4 == 0 ? 3 : 0))
            send(.leftMouseDragged, end)
            try? await Task.sleep(for: .milliseconds(12))
        }
        send(.leftMouseUp, end)
        try? await Task.sleep(for: .seconds(2))
        let after = model.pageWritingBlocks()
        let added = after.filter { b in !before.contains { $0.uid == b.uid } }
        let grown = after.filter { b in before.contains { $0.uid == b.uid && $0.drawing != b.drawing } }
        let strokes = (added + grown).compactMap { try? DrawingFormat.decode($0.drawing) }.flatMap(\.strokes)
        let xs = strokes.flatMap { $0.points.map { $0[0] } }
        note("pen \(model.scriptureInk.active), hit \(hit.map { String(describing: type(of: $0)) } ?? "nothing"), "
             + "sections \(before.count) -> \(after.count), new \(added.map { "\($0.place.rawValue) v\($0.start)" }), grown \(grown.count), "
             + "strokes \(strokes.count), width \(xs.isEmpty ? 0 : (xs.max()! - xs.min()!))")
    }

    /// `macbookpen` (lane Pen on books): with a book open in the reader (`readbook=`), the Pen on, a
    /// stroke of the mouse along a book paragraph's first line, then the highlighter across its second
    /// word, sent through the window as `macpen`'s; then what the page holds (the ink kept, its page
    /// and word, where its word is against where the stroke ran, and the highlight), in
    /// WOL_DRAG_OUT/drag.txt.
    static func macBookPen(_ model: AppModel) async {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["WOL_DRAG_OUT"] ?? NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func note(_ line: String) {
            let file = dir.appending(path: "drag.txt")
            let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            try? (old + "macbookpen: " + line + "\n").write(to: file, atomically: true, encoding: .utf8)
        }
        if !model.scriptureInk.active { model.setInking(true) }
        model.chooseInkPen(.ball)
        try? await Task.sleep(for: .seconds(3))
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) && $0.frame.width > 400 }) else {
            return note("no window")
        }
        // The book's text view: its ink layer's page is a book page's id ("book:…|key|number").
        guard let text = views(ChapterTextView.QuotingTextView.self, in: window.contentView).first(where: { $0.inkLayer.ink.chapter.contains("|") }),
              let session = model.openBooks.first(where: { $0.page?.id.id == text.inkLayer.ink.chapter }), let page = session.page,
              let g = text.inkLayer.geometry() else {
            return note("no book page (books open \(model.openBooks.count), pen \(model.scriptureInk.active))")
        }
        // The first paragraph of words on screen, its first two words.
        let visible = text.visibleRect
        guard let n = page.paragraphs.indices.map({ $0 + 1 }).first(where: { n in
                  page.paragraphs[n - 1].text.count > 40 && (g.place(verse: n, offset: 0).map { visible.contains($0.origin) } ?? false)
              }), let first = g.place(verse: n, offset: 0),
              let word = ScriptureInks.word(in: page.paragraphs[n - 1].text, at: 0) else {
            let places = (1...min(6, page.paragraphs.count)).map { n in g.place(verse: n, offset: 0).map { "\(n)@(\(Int($0.origin.x)),\(Int($0.origin.y)))" } ?? "\(n)@none" }
            return note("no paragraph of words on screen: window \(window.frame.size), text \(text.frame.size), visible \(visible), "
                        + "\(page.paragraphs.count) paragraphs, \(places.joined(separator: " "))")
        }
        let layer = text.inkLayer
        func send(_ type: NSEvent.EventType, _ p: CGPoint) {
            guard let e = NSEvent.mouseEvent(with: type, location: layer.convert(p, to: nil), modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            window.sendEvent(e)
        }
        func stroke(from start: CGPoint, length: CGFloat) async {
            send(.leftMouseDown, start)
            var end = start
            for i in 1...20 {
                end = CGPoint(x: start.x + length * CGFloat(i) / 20, y: start.y + (i % 5 == 0 ? 1 : 0))
                send(.leftMouseDragged, end)
                try? await Task.sleep(for: .milliseconds(12))
            }
            send(.leftMouseUp, end)
        }
        let before = model.actions.inks(resource: page.id.book.resource, book: page.id.key, chapter: page.id.number).count
        // A circle's worth under the first word: from its start, about its length.
        let start = CGPoint(x: first.origin.x, y: first.origin.y + first.em * 1.15)
        await stroke(from: start, length: max(24, CGFloat(word.end - word.start) * first.em * 0.5))
        try? await Task.sleep(for: .seconds(2))
        let kept = model.actions.inks(resource: page.id.book.resource, book: page.id.key, chapter: page.id.number)
        let placed = model.inkOnPage(page).last
        let at = placed.flatMap { g.place(verse: $0.verse, offset: $0.offset) }
        note("pen \(model.scriptureInk.active), page \(page.id.id), paragraph \(n), ink \(before) -> \(kept.count), "
             + "on \(kept.last.map { "¶\($0.start) “\($0.quote)” \($0.startOffset)" } ?? "nothing"), "
             + "word at \(at.map { "(\(Int($0.origin.x)), \(Int($0.origin.y)))" } ?? "none") stroke from (\(Int(start.x)), \(Int(start.y))), "
             + "bible ink \(model.chapterInk.count), note \(kept.last?.noteUID ?? "none")")
        // The highlighter across the paragraph's second line's start.
        model.scriptureInk.highlighting = true
        let marksBefore = model.marks(onPage: page).count
        await stroke(from: CGPoint(x: first.origin.x, y: first.origin.y + first.em * 0.6), length: first.em * 4)
        try? await Task.sleep(for: .seconds(2))
        let marks = model.marks(onPage: page)
        note("highlights \(marksBefore) -> \(marks.count), on \(marks.last.map { "¶\($0.anchor.start) “\($0.anchor.quote)” \($0.mark.color)" } ?? "nothing")")
        model.scriptureInk.highlighting = false
        model.chooseInkPen(.ball)
        // Step 2: a stroke in the book's writing margin, beside paragraph n.
        let writing = text.writingLayer
        if let lane = writing.targets()?.lane, lane.width > 40 {
            let at = CGPoint(x: lane.minX + 14, y: first.origin.y + first.em * 0.6)
            await stroke(from: writing.convert(at, to: layer), length: 60)
            try? await Task.sleep(for: .seconds(2))
            let blocks = model.bookWritingBlocks(session)
            note("margin \(Int(lane.width)) wide: " + blocks.map { "\($0.place.rawValue) ¶\($0.start) \(PageWritings.strokes($0.drawing).count) strokes" }.joined(separator: ", "))
        } else {
            note("no writing margin (spec \(writing.spec == nil ? "none" : "lane \(writing.spec!.lane) \(Int(writing.spec!.laneWidth))"), text \(Int(text.frame.width)) wide)")
        }
        // Make room under paragraph n, then a stroke in it.
        session.selection = AppModel.Selection(start: n, end: n, startOffset: word.start, endOffset: word.end)
        model.surface = session
        model.makeRoom(lines: 4)
        guard let room = model.bookWritingBlocks(session).first(where: { $0.place == .room }) else { return note("no room made") }
        // The page lays the room out on its next turns.
        var found: PageWritingTargets.Area?
        for _ in 0..<20 where found == nil {
            try? await Task.sleep(for: .milliseconds(500))
            found = writing.targets()?.areas.first { $0.uid == room.uid }
        }
        guard let target = found else {
            return note("room under ¶\(room.end) made, not on the page (areas \(writing.targets()?.areas.map(\.place.rawValue) ?? []), "
                        + "spec blocks \(writing.spec?.blocks.count ?? 0))")
        }
        await stroke(from: writing.convert(CGPoint(x: target.frame.minX + 30, y: target.frame.minY + 20), to: layer), length: 120)
        try? await Task.sleep(for: .seconds(2))
        let roomNow = model.bookWritingBlocks(session).first { $0.uid == room.uid }
        note("room under ¶\(room.end): \(roomNow.map { PageWritings.strokes($0.drawing).count } ?? 0) strokes, "
             + "anchored “\(model.actions.pageWriting(room.uid)?.quote.prefix(30) ?? "")”")
    }

    /// `macline`: the line between the first two side-by-side tiles pressed and dragged as the Mac's
    /// TileClickWatcher takes a mouse (the press posted to the app's queue, so its event monitor sees
    /// it; the pointer fed from here, as a locked Mac moves none): in the page's height 240 points
    /// left, then far past the Bible's least, then from the strips' band 300 right, then a
    /// double-click. What the tiles held after each, in WOL_DRAG_OUT/drag.txt. The window server's
    /// part (a press in the band taken as a move of the window) still needs real input.
    static func macLine(_ model: AppModel) async {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["WOL_DRAG_OUT"] ?? NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func note(_ line: String) {
            let file = dir.appending(path: "drag.txt")
            let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            try? (old + "macline: " + line + "\n").write(to: file, atomically: true, encoding: .utf8)
        }
        try? await Task.sleep(for: .seconds(3))
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) && $0.frame.width > 400 }),
              let content = window.contentView else { return note("no window") }
        let room = TileDrag.debugRoom
        func describe() -> String {
            let shown = model.tiles.shown(in: room.size).tiles.count
            let widths = model.tiles.frames(in: room.size).values.map { Int($0.width) }.sorted()
            return "\(model.tiles.tiles.count) tiles, \(shown) shown, widths \(widths)"
        }
        func line() -> Tiles.Line? { model.tiles.lines(in: room.size).first { $0.axis == .columns } }
        func inWindow(_ p: CGPoint) -> NSPoint { NSPoint(x: room.minX + p.x, y: content.bounds.height - (room.minY + p.y)) }
        final class Feed { var point = NSPoint.zero; var down = false }
        let feed = Feed()
        func press(at p: NSPoint, clicks: Int = 1) {
            guard let e = NSEvent.mouseEvent(with: .leftMouseDown, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1) else { return }
            NSApp.postEvent(e, atStart: false)
        }
        guard line() != nil else { return note("no line between side-by-side tiles: \(describe())") }
        note("start: \(describe())")
        for (label, inBand, dx) in [("page height, 240 left", false, -240.0), ("far past the Bible's least", false, -2000.0), ("strips' band, 300 right", true, 300.0)] {
            guard let l = line() else { return note("\(label): the line went (\(describe()))") }
            let y = inBand ? l.split.minY + 10 : l.split.minY + TilesView.stripHeight + 200
            let start = inWindow(CGPoint(x: l.at, y: y))
            let startScreen = window.convertPoint(toScreen: start)
            feed.point = startScreen
            feed.down = true
            TileDrag.debugPointer = { (feed.point, feed.down) }
            press(at: start)
            try? await Task.sleep(for: .milliseconds(150))
            for i in 1...20 {
                feed.point = NSPoint(x: startScreen.x + dx * Double(i) / 20, y: startScreen.y)
                try? await Task.sleep(for: .milliseconds(20))
            }
            feed.down = false
            try? await Task.sleep(for: .milliseconds(300))
            TileDrag.debugPointer = nil
            note("\(label): \(describe())")
        }
        if let l = line() {
            press(at: inWindow(CGPoint(x: l.at, y: l.split.minY + TilesView.stripHeight + 200)), clicks: 2)
            try? await Task.sleep(for: .milliseconds(500))
            note("double-click: \(describe())")
        }
    }

    static func tabDragStep(_ step: String, _ model: AppModel) async -> Bool {
        if step == "macquit" {
            putBackPreferences()
            exit(0)
        }
        if step.hasPrefix("dragshow=") {
            // dragshow=<tab>:<x>:<y>: the tab held mid-drag at that point of the tiles' space, for a
            // picture of the drop zone (WOL_MAC_THEN with WOL_MAC_WINDOW).
            let p = step.dropFirst(9).split(separator: ":").map(String.init)
            if p.count >= 3, let x = Double(p[p.count - 2]), let y = Double(p[p.count - 1]) {
                TileDrag.debugCurrent?.point = CGPoint(x: x, y: y)
                TileDrag.debugCurrent?.tab = p.dropLast(2).joined(separator: ":")
            }
            return true
        }
        if step == "macline" {
            await macLine(model)
            return true
        }
        if step == "macpen" {
            await macPen(model)
            return true
        }
        if step == "macbookpen" {
            await macBookPen(model)
            return true
        }
        guard step.hasPrefix("macwait=") else { return false }
        // The steps can run before the window shows (an unlocked Mac, 2026-10-20: no window yet, so
        // no faces.txt, and macquit ended the run): wait up to 15 s for it.
        func shown() -> NSWindow? { NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.titled) && $0.frame.width > 400 } }
        for _ in 0..<30 where shown() == nil { try? await Task.sleep(for: .milliseconds(500)) }
        guard let window = shown(), let screen = NSScreen.screens.first else { return true }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(600))
        // Tiles' space (top-left origin in the window) to the screen's, top-left origin.
        func onScreen(_ f: CGRect) -> CGRect {
            let height = window.contentView?.bounds.height ?? 0
            let s = window.convertToScreen(CGRect(x: f.minX, y: height - f.maxY, width: f.width, height: f.height))
            return CGRect(x: s.minX, y: screen.frame.height - s.maxY, width: s.width, height: s.height)
        }
        let room = TileDrag.debugRoom
        // Written again each second: a drag moves the faces the next one starts from.
        func writeFaces() {
            var lines = ["pid \(ProcessInfo.processInfo.processIdentifier)"]
            func line(_ key: String, _ f: CGRect) { lines.append("\(key) \(f.minX) \(f.minY) \(f.width) \(f.height)") }
            line("tiles", onScreen(room))
            for (id, face) in (TileDrag.debugCurrent?.faces ?? [:]).sorted(by: { $0.key < $1.key }) where model.tiles.contains(id) {
                line("tab." + id, onScreen(face.offsetBy(dx: room.minX, dy: room.minY)))
            }
            // The lines between tiles (lane Write on the Bible): a piece of each in the pages' height
            // (`line.N`) and in the strips' band (`band.N`), for a drag of the line.
            for (i, l) in model.tiles.lines(in: room.size).enumerated() where l.axis == .columns {
                line("line.\(i)", onScreen(CGRect(x: l.at - 1, y: l.split.minY + TilesView.stripHeight + 60, width: 2, height: 20)
                    .offsetBy(dx: room.minX, dy: room.minY)))
                line("band.\(i)", onScreen(CGRect(x: l.at - 1, y: l.split.minY + 8, width: 2, height: 12).offsetBy(dx: room.minX, dy: room.minY)))
            }
            // The Bible's writing margin where it shows (the Pen on): its part on screen, for a stroke there.
            if let writing = Self.views(PageWritingLayer.self, in: window.contentView).first, let lane = writing.targets()?.lane {
                let shown = lane.intersection(writing.visibleRect).insetBy(dx: 0, dy: 40)
                if !shown.isEmpty {
                    let w = window.convertToScreen(writing.convert(shown, to: nil))
                    line("lane", CGRect(x: w.minX, y: screen.frame.height - w.maxY, width: w.width, height: min(w.height, 60)))
                }
            }
            let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["WOL_DRAG_OUT"] ?? NSTemporaryDirectory())
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? lines.joined(separator: "\n").write(to: dir.appending(path: "faces.txt"), atomically: true, encoding: .utf8)
        }
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["WOL_DRAG_OUT"] ?? NSTemporaryDirectory())
        writeFaces()
        func describe() -> String {
            model.tiles.tiles.map { t in "[" + t.tabs.map { $0 == t.front ? "*" + $0 : $0 }.joined(separator: " ") + "]" }.joined(separator: " ")
                + " shares \((model.tiles.root.shares ?? []).map { String(format: "%.3f", $0) }) shown \(model.tiles.shown(in: room.size).tiles.count)"
                + " alone \(model.tiles.alone != nil) pen \(model.scriptureInk.active)"
        }
        // The window settled first (Stage Manager slides a new one onto the stage).
        try? await Task.sleep(for: .seconds(3))
        let origin = window.frame.origin, starts = TileDrag.debugStarts, before = describe()
        TileDrag.debugMovableAtPress = nil
        TileDrag.debugLog = ["settled at \(origin)"]
        for _ in 0..<Int(Double(step.dropFirst(8)) ?? 10) {
            try? await Task.sleep(for: .seconds(1))
            writeFaces()
        }
        let windows = NSApp.windows.filter { $0.isVisible && $0.styleMask.contains(.titled) && $0.frame.width > 400 }.count
        let summary = "\(before) -> \(describe()); windows \(windows); tab drags \(TileDrag.debugStarts - starts); window moved \(window.frame.origin != origin); movable \(window.isMovable), at the press \(TileDrag.debugMovableAtPress.map(String.init(describing:)) ?? "no press on a tab")\n  " + TileDrag.debugLog.joined(separator: "\n  ") + "\n"
        let file = dir.appending(path: "drag.txt")
        let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try? (old + summary).write(to: file, atomically: true, encoding: .utf8)
        return true
    }
}
#endif
