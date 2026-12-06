#if DEBUG && os(macOS)
import AppKit
import SwiftUI

/// Whether the toolbar's scroll pocket can reach the tiles' strips (the task tracker's view tabs were a blur under
/// theirs, 2026-11-18). On macOS 26 and 27 a scroll view under a bar has a pocket (`NSScrollPocket`): a
/// panel whose backdrop layer (`PocketBlur`) blurs what is under it once content scrolls there. A
/// `NavigationSplitView` column has one for the window's toolbar too, in its `NSTitlebarBackgroundView`.
/// This window has no title row and no toolbar items (RootView's ClearWindowToolbar), and the strips
/// stand in the title bar's height, so anything of the kind that showed there would lie right on them.
/// What was found (2026-11-19, `native/AGENTS.md` › The Mac window): the columns' backings are hidden
/// and empty, and each page's scroll view does have a pocket on its strip, cut away with the rest of
/// the page above its frame (TilesView's TilePageClip).
///   macpocket[=label]   where each strip is, the window's `contentLayoutRect`, every pocket (its frame,
///                       the part nothing clips, and whether it is drawn after a strip's tab row), each
///                       title bar backing and scroll view near the top, and CLEAR or EXPOSED, added to
///                       WOL_DRAG_OUT/pocket.txt; the window's top as its views draw it in <label>.png.
///                       Never brings the copy forward: a pocket's parts are hidden while the app isn't
///                       active, so this says where things are, not whether a blur is drawn.
///   macpocketscroll=N   every page scroll view that has a pocket scrolled down N points.
///   macfront, macfull   the copy in front; its window into full screen or out of it. Both only with
///                       `WOL_POCKET_FRONT=1`: they take the screen, so only with the author's OK.
extension DebugScene {
    static func toolbarPocketStep(_ step: String, _ model: AppModel) async -> Bool {
        func shown() -> NSWindow? { NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.titled) && $0.frame.width > 400 } }
        if step == "macfull" || step == "macfront" {
            guard ProcessInfo.processInfo.environment["WOL_POCKET_FRONT"] == "1", let window = shown() else {
                ToolbarPocketProbe.note("\(step): not asked for (WOL_POCKET_FRONT=1), or no window")
                return true
            }
            if step == "macfront" {
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .seconds(3))  // Stage Manager slides it onto the stage
            } else {
                window.toggleFullScreen(nil)
                try? await Task.sleep(for: .seconds(5))
            }
            return true
        }
        if step.hasPrefix("macpocketscroll=") {
            // Every page scroll view with a pocket, scrolled down by this much: what a pocket does to
            // a strip shows only with content under it.
            guard let window = shown(), let frame = window.contentView?.superview else { return true }
            let by = CGFloat(Double(step.dropFirst(16)) ?? 200)
            for view in ToolbarPocketProbe.all(under: frame) {
                guard let scroll = view as? NSScrollView, scroll.hasVerticalScroller || scroll.frame.height > 200,
                      scroll.subviews.contains(where: { ToolbarPocketProbe.name($0).contains("ScrollPocket") }),
                      let document = scroll.documentView else { continue }
                let clip = scroll.contentView
                let down: CGFloat = document.isFlipped ? by : -by
                clip.scroll(to: CGPoint(x: clip.bounds.minX, y: clip.bounds.minY + down))
                scroll.reflectScrolledClipView(clip)
            }
            try? await Task.sleep(for: .seconds(1))
            return true
        }
        guard step == "macpocket" || step.hasPrefix("macpocket=") else { return false }
        let label = step.hasPrefix("macpocket=") ? String(step.dropFirst(10)) : "window"
        for _ in 0..<30 where shown() == nil { try? await Task.sleep(for: .milliseconds(500)) }
        guard let window = shown() else { ToolbarPocketProbe.note("POCKETPROBE \(label): no window"); return true }
        try? await Task.sleep(for: .seconds(1))
        ToolbarPocketProbe.note(ToolbarPocketProbe.report(label, window: window, model: model))
        ToolbarPocketProbe.picture(of: window, named: label)
        return true
    }
}

@MainActor
enum ToolbarPocketProbe {
    /// How far down a full-screen window's title bar backing reached in the task tracker on this Mac (toolbar 52 + 33).
    static let deepest: CGFloat = 85

    static func note(_ text: String) {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["WOL_DRAG_OUT"] ?? NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: "pocket.txt")
        let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try? (old + text + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    /// The window's top 240 points (or `WOL_POCKET_PICTURE` points) as its views draw them, into WOL_DRAG_OUT/<label>.png: what is
    /// clipped away and what lies over a strip, wherever the window is (Stage Manager's strip, behind
    /// another app). A backdrop layer's blur isn't drawn this way.
    static func picture(of window: NSWindow, named label: String) {
        guard let frame = window.contentView?.superview else { return }
        let tall = CGFloat(Double(ProcessInfo.processInfo.environment["WOL_POCKET_PICTURE"] ?? "") ?? 240)  // the whole window: 4000
        let band = CGRect(x: 0, y: frame.isFlipped ? 0 : max(0, frame.bounds.height - tall), width: frame.bounds.width, height: min(tall, frame.bounds.height))
        guard let rep = frame.bitmapImageRepForCachingDisplay(in: band) else { return }
        frame.cacheDisplay(in: band, to: rep)
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["WOL_DRAG_OUT"] ?? NSTemporaryDirectory())
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: "\(label).png"))
    }

    /// A view's frame in the window, from its top-left corner.
    static func place(_ view: NSView, in window: NSWindow) -> CGRect {
        let r = view.convert(view.bounds, to: nil)
        return CGRect(x: r.minX, y: window.frame.height - r.maxY, width: r.width, height: r.height)
    }

    static func name(_ view: NSView) -> String { String(describing: type(of: view)) }

    static func all(under root: NSView) -> [NSView] {
        var found: [NSView] = [], queue = [root]
        while !queue.isEmpty {
            let view = queue.removeFirst()
            found.append(view)
            queue += view.subviews
        }
        return found
    }

    static func inside(_ view: NSView, _ holder: NSView?) -> Bool {
        var walker: NSView? = view
        while let v = walker { if v === holder { return true }; walker = v.superview }
        return false
    }

    /// The part of a view nothing above it clips away, in the window from its top-left corner: SwiftUI
    /// clips a tile's page to its frame, so what a scroll view holds above that isn't drawn.
    static func visible(_ view: NSView, in window: NSWindow) -> CGRect {
        var rect = place(view, in: window)
        var walker = view.superview
        while let v = walker {
            if v.clipsToBounds || v.layer?.masksToBounds == true || v.layer?.mask != nil || v is NSClipView {
                rect = rect.intersection(place(v, in: window))
            }
            // A layer between two views (SwiftUI's own, for `.clipped()`) clips as well.
            var layer = v.layer?.superlayer
            while let l = layer, l !== v.superview?.layer {
                if l.masksToBounds || l.mask != nil, let root = window.contentView?.superview?.layer {
                    let r = root.convert(l.bounds, from: l)
                    let flipped = root.isGeometryFlipped ? r : CGRect(x: r.minX, y: window.frame.height - r.maxY, width: r.width, height: r.height)
                    rect = rect.intersection(flipped)
                }
                layer = l.superlayer
            }
            walker = v.superview
        }
        return rect.isNull ? .zero : rect
    }

    /// Where a layer comes in the window's drawing, back to front.
    static func paintOrder(of target: CALayer, under root: CALayer) -> Int? {
        var index = 0, found: Int?
        func walk(_ layer: CALayer) {
            if found != nil { return }
            if layer === target { found = index; return }
            index += 1
            for sub in (layer.sublayers ?? []).enumerated().sorted(by: { ($0.element.zPosition, $0.offset) < ($1.element.zPosition, $1.offset) }).map(\.element) { walk(sub) }
        }
        walk(root)
        return found
    }

    /// The strips' own scroll views (each strip's row of tabs): short, with no scroller, in a strip.
    static func tabRows(in window: NSWindow, model: AppModel) -> [NSScrollView] {
        guard let frame = window.contentView?.superview else { return [] }
        let strips = strips(in: window, model: model)
        return all(under: frame).compactMap { $0 as? NSScrollView }.filter { scroll in
            let r = place(scroll, in: window)
            return r.height <= TilesView.stripHeight + 2 && strips.contains { $0.strip.insetBy(dx: -2, dy: -2).contains(r) }
        }
    }

    static func text(_ r: CGRect) -> String { "\(Int(r.minX.rounded())),\(Int(r.minY.rounded())) \(Int(r.width.rounded()))x\(Int(r.height.rounded()))" }

    /// Each strip showing, in the window from its top-left corner: the tiles' place (TilesView reports
    /// it) and each shown tile's frame in it.
    static func strips(in window: NSWindow, model: AppModel) -> [(id: String, strip: CGRect, tile: CGRect)] {
        guard let content = window.contentView else { return [] }
        let host = place(content, in: window)
        let room = TileDrag.debugRoom
        guard room.width > 0, room.height > 0 else { return [] }
        let shown = model.tiles.shown(in: room.size, single: false)
        let frames = shown.frames(in: room.size)
        return shown.tiles.compactMap { tile in
            guard let f = frames[tile.id] else { return nil }
            let whole = f.offsetBy(dx: host.minX + room.minX, dy: host.minY + room.minY)
            return (tile.id, CGRect(x: whole.minX, y: whole.minY, width: whole.width, height: TilesView.stripHeight), whole)
        }
    }

    /// A pocket that shows (not one put away with a closed sidebar), or a column's title bar backing
    /// that shows or holds anything, since that is where a column's own pocket lives. Hidden and empty,
    /// as a window with no toolbar leaves the backings, they draw nothing.
    static func chrome(in window: NSWindow) -> [NSView] {
        guard let frame = window.contentView?.superview else { return [] }
        return all(under: frame).filter { view in
            if name(view).contains("ScrollPocket") { return !view.isHiddenOrHasHiddenAncestor }
            if name(view).contains("TitlebarBackground") { return !view.isHiddenOrHasHiddenAncestor || !view.subviews.isEmpty }
            return false
        }
    }

    /// What of the title bar's reaches a strip: empty when nothing can blur or cover the tabs. Only
    /// the part of a pocket that nothing clips counts.
    static func reaching(in window: NSWindow, model: AppModel) -> [String] {
        let strips = strips(in: window, model: model)
        guard !strips.isEmpty else { return ["the strips reported no place"] }
        var out: [String] = []
        // A toolbar with anything in it is a row of the window's (decision 118: there is none): the
        // title bar grows to 52 points over the strips' place. A page pushed in a tab's stack brings
        // one, with the system's Back (found 2026-11-19).
        if let toolbar = window.toolbar, toolbar.isVisible, !toolbar.items.isEmpty {
            out.append("the window has a toolbar of \(toolbar.items.count) items (\(toolbar.items.map(\.itemIdentifier.rawValue).joined(separator: ", ")))")
        }
        if tabRows(in: window, model: model).isEmpty { out.append("no strip's row of tabs is in the window") }
        for strip in strips {
            for view in chrome(in: window) {
                let r = visible(view, in: window), on = r.intersection(strip.strip)
                guard on.width > 1, on.height > 1 else { continue }
                out.append("\(name(view)) \(text(r))\(view.isHiddenOrHasHiddenAncestor ? " (hidden, \(view.subviews.count) inside)" : "") lies on tile \(strip.id)'s strip \(text(strip.strip)) by \(text(on))")
            }
        }
        return out
    }

    /// Pockets showing in a page's top, under its strip, as far down as a full-screen title bar backing
    /// went in the task tracker: a page's own scroll view under a bar of its own (a row set in with
    /// `safeAreaInset`), which SwiftUI draws over it. Told, not failed.
    static func inPages(in window: NSWindow, model: AppModel) -> [String] {
        var out: [String] = []
        for strip in strips(in: window, model: model) {
            let band = CGRect(x: strip.tile.minX, y: strip.strip.maxY, width: strip.tile.width, height: max(0, min(deepest, strip.tile.height) - strip.strip.height))
            for view in chrome(in: window) {
                let r = visible(view, in: window), on = r.intersection(band)
                if on.width > 1, on.height > 1 { out.append("\(name(view)) \(text(r)) under \(view.superview.map(name) ?? "-")") }
            }
        }
        return out
    }

    static func report(_ label: String, window: NSWindow, model: AppModel) -> String {
        guard let content = window.contentView, let frame = content.superview else { return "POCKETPROBE \(label): no content view" }
        let height = window.frame.height
        let layout = window.contentLayoutRect
        let split = all(under: frame).first { $0 is NSSplitView } as? NSSplitView
        var out = ["POCKETPROBE \(label): window #\(window.windowNumber) \(Int(window.frame.width))x\(Int(height)) active \(NSApp.isActive) key \(window.isKeyWindow) "
            + "full \(window.styleMask.contains(.fullScreen)) fullSizeContent \(window.styleMask.contains(.fullSizeContentView)) "
            + "screen \(Int(window.screen?.frame.width ?? 0))x\(Int(window.screen?.frame.height ?? 0)) notch \(window.screen?.safeAreaInsets.top ?? 0)"]
        out.append("contentLayoutRect from the top \(Int(height - layout.maxY)), \(Int(layout.width))x\(Int(layout.height)); content safe area top \(content.safeAreaInsets.top); "
            + "toolbar \(window.toolbar.map { "\($0.items.count) items, visible \($0.isVisible), style \(window.toolbarStyle.rawValue)" } ?? "none"); "
            + "title hidden \(window.titleVisibility == .hidden) transparent \(window.titlebarAppearsTransparent)")
        if let split {
            out.append("split view \(text(place(split, in: window))): " + split.arrangedSubviews.map { "\(name($0)) \(text(place($0, in: window)))" }.joined(separator: " | "))
        } else { out.append("split view: none") }
        let strips = strips(in: window, model: model)
        out.append("strips " + (strips.isEmpty ? "unknown" : strips.map { "\($0.id) \(text($0.strip)) of tile \(text($0.tile))" }.joined(separator: " | ")))
        // Everything of the title bar's and the toolbar's in the window's top, pockets among them.
        let words = ["ScrollPocket", "Titlebar", "Toolbar", "EdgeEffect", "Glass", "VisualEffect", "Backdrop"]
        for view in all(under: frame) where words.contains(where: name(view).contains) {
            let r = place(view, in: window)
            guard r.minY < 160, r.width > 0, r.height > 0 else { continue }
            out.append("chrome \(name(view)) \(text(r)) hidden \(view.isHidden) hiddenAbove \(view.isHiddenOrHasHiddenAncestor) alpha \(view.alphaValue) "
                + "inSplit \(inside(view, split)) subviews \(view.subviews.count) under \(view.superview.map(name) ?? "-")")
        }
        for view in all(under: frame) where name(view).contains("TitlebarBackground") && !view.subviews.isEmpty {
            out.append("backing \(text(place(view, in: window))) holds " + all(under: view).dropFirst().map { "\(name($0)) \(text(place($0, in: window)))\($0.isHidden ? " hidden" : "")" }.joined(separator: ", "))
        }
        for view in all(under: frame) where name(view).contains("ScrollPocket") {
            func tree(_ v: NSView, _ depth: Int) -> String {
                let own = "\(name(v))[\(Int(v.frame.width))x\(Int(v.frame.height))\(v.isHidden ? " hidden" : "") a\(v.alphaValue)]"
                guard depth < 3, !v.subviews.isEmpty else { return own }
                return own + "{" + v.subviews.map { tree($0, depth + 1) }.joined(separator: ", ") + "}"
            }
            func layers(_ l: CALayer, _ depth: Int) -> String {
                let filters = (l.backgroundFilters ?? []).map { String(describing: $0) }.joined(separator: "+")
                let own = "\(String(describing: type(of: l)))\(l.name.map { " '\($0)'" } ?? "")[\(Int(l.bounds.width))x\(Int(l.bounds.height))\(l.isHidden ? " hidden" : "") o\(l.opacity)\(filters.isEmpty ? "" : " bg:" + filters)]"
                guard depth < 3, let subs = l.sublayers, !subs.isEmpty else { return own }
                return own + "{" + subs.map { layers($0, depth + 1) }.joined(separator: ", ") + "}"
            }
            var order = "paint order unknown"
            if let root = frame.layer, let own = view.layer, let mine = paintOrder(of: own, under: root) {
                let rows = tabRows(in: window, model: model).compactMap { $0.layer.flatMap { paintOrder(of: $0, under: root) } }
                order = "painted at \(mine), the strips' tab rows at \(rows)" + (rows.contains { $0 < mine } ? ": in front of a tab row" : ": behind every tab row")
            }
            out.append("pocket \(text(place(view, in: window))) showing \(text(visible(view, in: window))) under \(view.superview.map(name) ?? "-") \(view.superview.map { text(place($0, in: window)) } ?? ""); \(order)")
            out.append("pocket views \(tree(view, 0))")
            if let layer = view.layer { out.append("pocket layers \(layers(layer, 0))") }
        }
        for view in all(under: frame) {
            guard let scroll = view as? NSScrollView else { continue }
            let r = place(scroll, in: window)
            guard r.minY < 160, r.width > 0, r.height > 0 else { continue }
            out.append("scroll \(name(scroll)) \(text(r)) insets top \(scroll.contentInsets.top) auto \(scroll.automaticallyAdjustsContentInsets) "
                + "h\(scroll.hasHorizontalScroller) v\(scroll.hasVerticalScroller) inSplit \(inside(scroll, split))")
        }
        // The root hosting view's own layers, back to front: an overlay's come after the split view's.
        if let rootLayer = content.layer, let splitLayer = split?.layer {
            func holds(_ layer: CALayer, _ target: CALayer) -> Bool {
                var walker: CALayer? = target
                while let l = walker { if l === layer { return true }; walker = l.superlayer }
                return false
            }
            let lines = (rootLayer.sublayers ?? []).enumerated().map { index, layer -> String in
                let r = rootLayer.convert(layer.bounds, from: layer)
                return "#\(index) \(String(describing: type(of: layer))) \(text(r))\(holds(layer, splitLayer) ? " SPLIT" : "")"
            }
            out.append("root layers: " + lines.joined(separator: " | "))
        }
        // What a click on each strip's middle would reach.
        for strip in strips {
            let point = CGPoint(x: strip.strip.midX, y: height - strip.strip.midY)
            guard let hit = frame.hitTest(frame.convert(point, from: nil)) else { out.append("hit \(strip.id): nothing"); continue }
            var chain: [String] = [], walker: NSView? = hit
            while let v = walker, chain.count < 5 { chain.append(name(v)); walker = v.superview }
            out.append("hit \(strip.id): \(chain.joined(separator: " < ")) inSplit \(inside(hit, split))")
        }
        let below = inPages(in: window, model: model)
        if !below.isEmpty { out.append("in a page's top \(Int(deepest)) points, under its strip: " + below.joined(separator: "; ")) }
        let reaching = reaching(in: window, model: model)
        out.append(reaching.isEmpty ? "POCKETPROBE \(label) CLEAR: every strip is in the window with its tabs, and nothing of the title bar's lies on one"
                   : "POCKETPROBE \(label) EXPOSED: " + reaching.joined(separator: "; "))
        return out.joined(separator: "\n  ")
    }
}
#endif
