import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#endif

#if DEBUG
/// The drawing box's Take Screenshot and Convert to Text sheets (Views/SelectionSheets.swift), drawn
/// off-screen on the Mac: with `WOL_SELECT_SHEETS=1` and WOL_SNAPSHOT, convert-sheet.png (once it has
/// read "Held by God / Romans 8 28" traced as pen strokes), screenshot-sheet.png (light and dark), and
/// the picture itself as screenshot.png (the clipboard swapped for that file, so the real one is
/// never touched), with the words read in summary-select.txt. The box itself, with the lasso holding
/// the traced writing, is `WOL_DEMO=drawing WOL_DRAWING_OPEN=write WOL_MAC_WINDOW=…`'s
/// drawing-window.png. On the iPad, SelectionToolsUITests shows both sheets by touch.
extension DebugScene {
    static func selectHosted(_ model: AppModel, into dir: URL) async {
        #if os(macOS)
        guard ProcessInfo.processInfo.environment["WOL_SELECT_SHEETS"] == "1" else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let page = traced(["Held by God", "Romans 8 28"])
        let selection = DrawingData(width: page.width, height: page.height, paper: "plain", strokes: page.strokes)
        PictureClipboard.copy = { png in try? png.write(to: dir.appending(path: "screenshot.png")) }
        let reading = await Task.detached { HandwritingConversion.read(selection) }.value
        try? ("read: " + reading.words.replacingOccurrences(of: "\n", with: " / ") + "\n")
            .write(to: dir.appending(path: "summary-select.txt"), atomically: true, encoding: .utf8)
        let sheets: [(String, AnyView)] = [
            ("convert-sheet", AnyView(ConvertHandwritingSheet(job: SelectionJob(kind: .convert, data: selection), style: TextStyle(),
                                                              pageWidth: Double(page.width)) { _ in })),
            ("screenshot-sheet", AnyView(SelectionScreenshotSheet(job: SelectionJob(kind: .screenshot, data: selection, title: "Romans 8:1")))),
        ]
        for (name, view) in sheets {
            for dark in [false, true] {
                let size = CGSize(width: 560, height: name == "convert-sheet" ? 560 : 480)
                let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10000, y: -10000), size: size), styleMask: [.borderless],
                                      backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let host = NSHostingView(rootView: view.environment(model).background(Color(nsColor: .windowBackgroundColor)))
                host.frame = CGRect(origin: .zero, size: size)
                window.contentView = host
                window.layoutIfNeeded()
                try? await Task.sleep(for: .seconds(3))
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: name + (dark ? "-dark.png" : ".png")))
                }
                window.contentView = nil
            }
        }
        #endif
    }
}
#endif
