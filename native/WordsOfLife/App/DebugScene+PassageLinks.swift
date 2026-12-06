import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

#if DEBUG
/// Debug steps for references as links (docs/lanes/passage-links.md), on a scratch store:
///   notewords=TEXT   the open note's words, typed through the editor's binding ("~" for a comma,
///                    which WOL_DEMO's steps can't hold): `note,notewords=See Rom 8:28~ v. 4.,save`
///   passage=REF[@VERSION]  the preview of REF (as a link's version named it) for the renders below
///   passageshow=REF[@VERSION]  (iPhone and iPad) the preview popped over the window's middle, as a
///                    tap on a reference shows it, for `xcrun simctl io … screenshot`
/// With WOL_SNAPSHOT on the Mac: passage-preview.png and -dark (the preview alone, 400 wide) and
/// passage-prose.png (made-up prose with its links). With WOL_PASSAGE_HOVER=1 and WOL_MAC_WINDOW too:
/// in the window, the first reference of a TextKit page (a book or commentary in the reader) and of
/// a SwiftUI Text (the commentary beside) opened as hovering opens them, their popovers drawn into
/// passage-hover-textkit.png and passage-hover-swiftui.png; passage-links.txt says what was found.
extension DebugScene {
    static var passageTarget: PassageLinks.Target?

    static func target(_ text: String, _ model: AppModel) -> PassageLinks.Target? {
        let parts = text.split(separator: "@", maxSplits: 1).map(String.init)
        guard case .passage(let ref)? = References.parse(parts[0], books: model.referenceBooks) else { return nil }
        return PassageLinks.Target(passage: ref, version: parts.count > 1 ? parts[1] : nil)
    }

    static func passageStep(_ step: String, _ model: AppModel) async -> Bool {
        if step.hasPrefix("notewords=") {
            model.editorText = String(step.dropFirst(10)).replacingOccurrences(of: "~", with: ",")
            return true
        }
        if step.hasPrefix("passage=") {
            passageTarget = target(String(step.dropFirst(8)), model)
            return true
        }
        // passagetab=REF: Notes in a tile at the Bible's right (made if the window has one tile), then
        // REF opened as a cross reference is (lane Cross-reference tabs), for the window's snapshot.
        if step.hasPrefix("passagetab=") {
            guard let target = target(String(step.dropFirst(11)), model) else { return true }
            if model.tiles.tiles.count == 1, let bible = model.tiles.tiles.first?.id {
                model.tiles.close(Tiles.Tab.study)
                _ = model.tiles.openInNewTile(Tiles.Tab.study, beside: bible, edge: model.columnEdge)
            }
            try? await Task.sleep(for: .seconds(1))  // the tiles drawn, so their room is known
            // Drawn off-screen only (WOL_SNAPSHOT): the room the snapshot's window gives, past the sidebar.
            if model.tilesRoom == .zero, let size = ProcessInfo.processInfo.environment["WOL_MAC_WINDOW"]?
                .split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
                model.tilesRoom = CGSize(width: size[0] - 260, height: size[1] - 40)
            }
            let opened = model.openPassageBeside(target)
            print("passagetab \(target.id): \(opened ? "tab in \(model.tiles.tile(holding: TabPage.passage(target.id).id)?.id ?? "?")" : "preview (no tile beside)")")
            return true
        }
        if step.hasPrefix("passageshow=") {
            #if os(iOS)
            guard let target = target(String(step.dropFirst(12)), model) else { return true }
            try? await Task.sleep(for: .seconds(1.5))
            guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
                  var presenter = window.rootViewController else { return true }
            while let next = presenter.presentedViewController { presenter = next }
            let actions = PassageLinkActions(go: { model.goToPassage($0.passage) })
            var host: UIViewController?
            let controls = PassagePreviewControls(open: { host?.dismiss(animated: true); actions.go(target) }, newWindow: nil,
                                                  close: { host?.dismiss(animated: true) }, hover: { _ in })
            let made = UIHostingController(rootView: PassagePreview(target: target, controls: controls).environment(model))
            made.sizingOptions = .preferredContentSize
            made.modalPresentationStyle = .popover
            if let pop = made.popoverPresentationController {
                pop.sourceView = window
                pop.sourceRect = CGRect(x: window.bounds.midX, y: window.bounds.height * 0.28, width: 1, height: 1)
                pop.permittedArrowDirections = [.up]
                pop.delegate = DebugPopoverStyle.shared
            }
            host = made
            presenter.present(made, animated: false)
            #endif
            return true
        }
        return false
    }

    static func passageLinksHosted(_ model: AppModel, into dir: URL) async {
        #if os(macOS)
        guard let target = passageTarget else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let controls = PassagePreviewControls(open: {}, newWindow: {}, close: {}, hover: { _ in })
        let prose = "Made-up prose for the links: compare Rom 8:28a, 30 and John 3:16 ESV; cf. v. 5 and 12:3; see Jude 3 and Ps 23 (a chapter alone stays words here)."
        let pages: [(String, AnyView, CGSize)] = [
            ("passage-preview", AnyView(PassagePreview(target: target, controls: controls)), CGSize(width: 400, height: 470)),
            ("passage-prose", AnyView(PassageText(model.linked(prose, context: PassageRef(book: "John", chapter: 3)))
                .font(.study(15)).padding(14).frame(width: 420, alignment: .leading)), CGSize(width: 420, height: 160)),
        ]
        for (name, view, size) in pages {
            for dark in [false, true] {
                let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10000, y: -10000), size: size), styleMask: [.borderless],
                                      backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let host = NSHostingView(rootView: view.modifier(PassageLinkRoot()).environment(model)
                    .defaultAppStorage(AppModel.viewDefaults).tint(Theme.accent).background(Theme.deskStyle))
                host.frame = CGRect(origin: .zero, size: size)
                window.contentView = host
                window.layoutIfNeeded()
                try? await Task.sleep(for: .seconds(2))
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: name + (dark ? "-dark.png" : ".png")))
                }
                window.contentView = nil
            }
        }
        try? "after the hosted renders: the renderer drew \(PassageLinkRects.debugDraws) times, \(PassageLinkRects.debugMarks) references in all\n"
            .write(to: dir.appending(path: "passage-links-hosted.txt"), atomically: true, encoding: .utf8)
        #endif
    }

    #if os(macOS)
    /// In the off-screen window (renderWindow, before it's drawn): the first reference of a TextKit
    /// page and of a SwiftUI Text opened as hovering opens them, and their popovers drawn.
    static func passageHoverInWindow(_ host: NSView, into dir: URL) async {
        guard ProcessInfo.processInfo.environment["WOL_PASSAGE_HOVER"] == "1" else { return }
        var lines: [String] = []
        // An off-screen window draws only when asked: once, so each Text's references are drawn
        // (PassageLinkRenderer notes where) before they're hovered.
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) { host.cacheDisplay(in: host.bounds, to: rep) }
        try? await Task.sleep(for: .seconds(0.3))
        // TextKit: a book's or commentary's page in the reader.
        var texts: [ChapterTextView.QuotingTextView] = []
        func find(_ view: NSView) {
            if let text = view as? ChapterTextView.QuotingTextView { texts.append(text) }
            for child in view.subviews { find(child) }
        }
        find(host)
        var opened = false
        for text in texts {
            guard let coordinator = text.delegate as? ChapterTextView.Coordinator, let layout = coordinator.parent?.layout,
                  let manager = text.layoutManager, let container = text.textContainer else { continue }
            var first: NSRange?
            layout.text.enumerateAttribute(ChapterLayout.targetKey, in: NSRange(location: 0, length: layout.text.length)) { value, range, stop in
                if case .passage? = ChapterLayout.target(value) { first = range; stop.pointee = true }
            }
            guard let first else { continue }
            let glyphs = manager.glyphRange(forCharacterRange: first, actualCharacterRange: nil)
            let rect = manager.boundingRect(forGlyphRange: NSRange(location: glyphs.location, length: 1), in: container)
                .offsetBy(dx: text.textContainerOrigin.x, dy: text.textContainerOrigin.y)
            text.scrollToVisible(rect.insetBy(dx: 0, dy: -80))
            guard let link = coordinator.passageLink(at: CGPoint(x: rect.midX, y: rect.midY), in: text), coordinator.previews(in: text) else {
                lines.append("textkit: a reference at \(first) but no link under its words")
                continue
            }
            lines.append("textkit: \(link.target.passage.formatted) at \(link.rect)")
            coordinator.passages.pointer(over: link)
            try? await Task.sleep(for: .seconds(0.6))  // past the 250 ms the hover waits
            lines.append("textkit shown: \(coordinator.passages.shown?.target.passage.formatted ?? "nothing")")
            try? await Task.sleep(for: .seconds(1.5))
            if let content = coordinator.passages.debugContent {
                // Room for it now its verses are in (a popover on screen follows preferredContentSize;
                // off screen it may lag behind, and the hosting view centres what it holds).
                content.setFrameSize(CGSize(width: 400, height: 420))
                lines.append("textkit popover asks for \(coordinator.passages.debugPreferredSize ?? .zero)")
                content.layoutSubtreeIfNeeded()
                if let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                    content.cacheDisplay(in: content.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: "passage-hover-textkit.png"))
                    lines.append("textkit popover drawn, \(content.bounds.size)")
                }
            }
            coordinator.passages.close()
            opened = true
            break
        }
        if !opened { lines.append("textkit: no page with a reference in the window") }
        // SwiftUI: the first Text whose references were drawn (the commentary beside, a note).
        let hovers = PassageHover.debugAll.allObjects.filter { $0.debugRectCount > 0 }
        lines.append("swiftui: \(PassageHover.debugAll.allObjects.count) texts with references, \(hovers.count) drawn with their rects; "
                     + "the renderer drew \(PassageLinkRects.debugDraws) times, \(PassageLinkRects.debugMarks) references in all")
        if let hover = hovers.first, hover.debugShowFirst() {
            lines.append("swiftui shown: \(hover.presented?.target.passage.formatted ?? "nothing") at \(hover.presented?.anchor ?? .zero)")
            try? await Task.sleep(for: .seconds(2))
            if drawPopovers(into: dir.appending(path: "passage-hover-swiftui.png")) { lines.append("swiftui popover drawn") }
            hover.close()
        }
        try? (lines.joined(separator: "\n") + "\n").write(to: dir.appending(path: "passage-links.txt"), atomically: true, encoding: .utf8)
    }

    /// Every popover window showing, drawn side by side into one picture.
    static func drawPopovers(into file: URL) -> Bool {
        let views = NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }.compactMap(\.contentView)
        guard let view = views.first, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: rep)
        return (try? rep.representation(using: .png, properties: [:])?.write(to: file)) != nil
    }
    #endif
}

#if os(iOS)
/// A popover on the iPhone too, for `passageshow=`.
final class DebugPopoverStyle: NSObject, UIPopoverPresentationControllerDelegate {
    static let shared = DebugPopoverStyle()
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }
}
#endif
#endif
