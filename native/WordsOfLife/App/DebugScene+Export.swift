import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#endif

#if DEBUG
/// Debug steps for exporting handwriting (HandwritingExport.swift, HandwritingExportSheet.swift):
///   export[=FORMAT]  open the export sheet (FORMAT letter, a4, onePage or picture, kept as the
///                    sheet's choice for this debug copy) on the open note's handwriting, else the
///                    open sermon's (or laneg-sermon's), else the newest note with handwriting
/// With WOL_SNAPSHOT: the file the sheet would make (export.pdf or export.png), and on the Mac the
/// sheet itself drawn off-screen (export-sheet.png, export-sheet-dark.png); on the iPad the sheet
/// is on screen for `xcrun simctl io … screenshot`.
extension DebugScene {
    static func exportStep(_ step: String, _ model: AppModel) -> Bool {
        guard step == "export" || step.hasPrefix("export=") else { return false }
        var options = HandwritingExport.Options.decoded(model.defaults.string(forKey: HandwritingExport.Options.key) ?? "")
        if let format = step.split(separator: "=").dropFirst().first.flatMap({ HandwritingExport.Format(rawValue: String($0)) }) {
            options.format = format
        }
        model.defaults.set(options.json, forKey: HandwritingExport.Options.key)
        if model.canExportHandwriting {
            model.exportHandwriting()
        } else if let uid = laneGSermon, let sermon = model.actions.sermon(uid) {
            model.exportHandwriting(sermon)
        } else if let newest = model.actions.fetch(Note.self)
            .filter({ $0.deletedAt == nil && !DrawingFormat.references(in: model.actions.body($0)).isEmpty })
            .max(by: { $0.createdAt < $1.createdAt }) {
            model.exportHandwriting(newest)
        }
        return true
    }

    static func exportHosted(_ model: AppModel, into dir: URL) async {
        guard let source = model.exportingHandwriting else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let options = HandwritingExport.Options.decoded(model.defaults.string(forKey: HandwritingExport.Options.key) ?? "")
        if let data = try? HandwritingExport.file(source, options: options) {
            try? data.write(to: dir.appending(path: "export.\(options.format.fileExtension)"))
        }
        #if os(macOS)
        for dark in [false, true] {
            let size = CGSize(width: 620, height: 780)
            let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10000, y: -10000), size: size), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let host = NSHostingView(rootView: HandwritingExportSheet(source: source).environment(model)
                .background(Color(nsColor: .windowBackgroundColor)))
            host.frame = CGRect(origin: .zero, size: size)
            window.contentView = host
            window.layoutIfNeeded()
            try? await Task.sleep(for: .seconds(2))
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: dark ? "export-sheet-dark.png" : "export-sheet.png"))
            }
            window.contentView = nil
        }
        #endif
    }
}
#endif
