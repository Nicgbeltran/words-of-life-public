import Foundation
import SwiftData
import SwiftUI
#if os(macOS)
import AppKit
#endif

#if DEBUG
/// Debug builds only: `WOL_DEMO` steps for moving between devices (lane E), on a scratch store, so
/// the screens can be seen without a second device or iCloud (nothing here syncs):
///   away-work        a note with words and handwriting left unfinished "on the iPad" (or "on the Mac"
///                    on an iPad), on the verse selected (else verse 1)
///   away-place=REF   another device read REF just now ("away-place=Romans 8:28")
///   away-recent      a few chapters read lately on another device
///   take-work        continue the first unfinished work offered
///   missing-drawing  a saved note whose drawing hasn't arrived
///   ledger=STATE     what sync's events have shown: waiting, sending, sent, received, offline, full,
///                    noaccount (with WOL_PRETEND_SYNC=1 the words read as on a syncing device)
///   pensets / arrangement   two pen sets, and an arrangement of the commentary beside the text
///   readiness        open the readiness page; on the Mac also drawn to readiness.png
///   banner           on the Mac, the reader column's top with its banner, to banner.png
/// `WOL_PRETEND_SYNC=1` shows the words a syncing device would (Store.syncShown); it never syncs.
@MainActor
extension DebugScene {
    static let otherDevice = "debug-other-device"

    static var otherName: String {
        #if os(macOS)
        return "iPad"
        #else
        return "The author’s MacBook Pro"
        #endif
    }

    static func awayStep(_ step: String, _ model: AppModel) async {
        let actions = StudyActions(context: model.context, device: otherName)
        switch step {
        case "away-work":
            let verse = model.selection?.start ?? 1
            model.selection = .init(start: verse, end: verse)
            guard let anchor = model.selectedAnchor() else { return }
            let e = AppModel.Editing(anchor: anchor, body: "The Spirit himself testifies — adoption, not slavery.\nAbba! Father!", original: "")
            let ink = (try? DrawingFormat.encode(sample)) ?? Data()
            let payload = WorkPayload(editing: e, typed: true, ink: ink, inkReplacing: nil, strokes: sample.strokes.count,
                                      hash: Unfinished.fingerprint(editing: e, ink: ink))
            _ = try? actions.keepWork(payload, uid: UUID().uuidString.lowercased(), deviceID: otherDevice, slot: 0,
                                      at: Date().addingTimeInterval(-25 * 60))
            model.selection = nil
            model.changed()
        case let s where s.hasPrefix("away-place="):
            let text = String(s.dropFirst(11))
            if case .passage(let ref)? = References.parse(text, books: model.books.map { ($0.name, $0.chapters) }) {
                _ = try? actions.visit(book: ref.book, chapter: ref.chapter, verse: ref.verse ?? 0, deviceID: otherDevice, at: Date().addingTimeInterval(-90))
                model.continuity.keepsPlaces = true
                model.continuity.activeSince = .now
                model.changed()
            }
        case "away-recent":
            let now = Date()
            for (i, (book, chapter, verse)) in [("Galatians", 4, 6), ("John", 15, 5), ("Psalms", 23, 1), ("Romans", 12, 2)].enumerated()
            where model.library.chapter(book, chapter) != nil {
                _ = try? actions.visit(book: book, chapter: chapter, verse: verse, deviceID: otherDevice, at: now.addingTimeInterval(Double(-3600 * (i + 2) * 7)))
            }
            model.changed()
        case let s where s.hasPrefix("fake-records="):
            // Chapter records that "arrived" but aren't built into the library yet (the first-run
            // reader's progress): placeholders on a scratch store, never Scripture.
            for i in 0..<(Int(s.dropFirst(13)) ?? 0) {
                model.context.insert(SourceChapter(resource: StudyBible.id, book: "Placeholder", chapter: i + 1, bookOrder: 99, testament: "NT",
                                                   sha256: String(format: "%064d", i), original: Data()))
            }
            try? model.context.save()
            model.changed()
        case "take-work":
            if let first = model.workOffers().first { model.takeUp(first) }
        case "missing-drawing":
            guard let chapter = model.chapter, let anchor = try? StudyActions.anchor(in: chapter, start: 2, end: 2) else { return }
            let missing = UUID().uuidString.lowercased()
            let note = Note(anchor: anchor)
            model.context.insert(note)
            model.context.insert(NoteRevision(noteUID: note.uid, parentUID: nil, body: "Sunday’s outline\n" + DrawingFormat.reference(missing),
                                              device: otherName))
            try? model.context.save()
            model.changed()
        case let s where s.hasPrefix("ledger="):
            var ledger = SyncLedger()
            let now = Date()
            switch s.dropFirst(7) {
            case "waiting": ledger.changed(at: now.addingTimeInterval(-120)); ledger.sentStart = now.addingTimeInterval(-3600); ledger.sentAt = now.addingTimeInterval(-3590)
            case "sending": ledger.changed(at: now.addingTimeInterval(-20)); ledger.apply(.init(id: UUID(), kind: .export, start: now, end: nil, succeeded: false))
            case "sent":
                ledger.changed(at: now.addingTimeInterval(-300))
                ledger.apply(.init(id: UUID(), kind: .export, start: now.addingTimeInterval(-240), end: now.addingTimeInterval(-238), succeeded: true))
                ledger.apply(.init(id: UUID(), kind: .import, start: now.addingTimeInterval(-60), end: now.addingTimeInterval(-58), succeeded: true))
            case "received": ledger.apply(.init(id: UUID(), kind: .import, start: now.addingTimeInterval(-60), end: now.addingTimeInterval(-58), succeeded: true))
            case "offline":
                ledger.changed(at: now.addingTimeInterval(-600))
                ledger.apply(.init(id: UUID(), kind: .export, start: now.addingTimeInterval(-30), end: now.addingTimeInterval(-29), succeeded: false,
                                   errorDomain: "CKErrorDomain", errorCode: 3, errorWords: "The Internet connection appears to be offline."))
            case "full":
                ledger.changed(at: now.addingTimeInterval(-600))
                ledger.apply(.init(id: UUID(), kind: .export, start: now.addingTimeInterval(-30), end: now.addingTimeInterval(-29), succeeded: false,
                                   errorDomain: "CKErrorDomain", errorCode: 25, errorWords: nil))
            case "noaccount": ledger.account = .noAccount
            default: break
            }
            model.pulse.ledger = ledger
        case "pensets":
            var tools = DrawingTools()
            tools.pen.colors = ["ink", "#1e40af", "#991b1b"]
            tools.marker.colors = ["gold", "#4ade80"]
            _ = try? model.actions.savePenSet(tools.pens, named: "Sermon pens")
            tools.pen.colors = ["#4b5563", "green"]
            _ = try? model.actions.savePenSet(tools.pens, named: "Study colours")
            model.changed()
        case "arrangement":
            let setup = StudyArrangement.Setup(beside: ["matthew-henry"], besideOpen: true, parallel: "", interlinear: false)
            _ = try? model.actions.saveArrangement(setup, named: "Romans with Matthew Henry")
            model.changed()
        case "readiness":
            model.showingReadiness = true
            #if os(macOS)
            if let dir = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"] {
                await render(ReadinessSheet().environment(model), size: CGSize(width: 600, height: 860), name: "readiness", into: URL(fileURLWithPath: dir))
            }
            #endif
        case "sidebar-bits":
            // The sidebar's parts this lane added (the window render leaves the sidebar out).
            #if os(macOS)
            if let dir = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"] {
                let bits = List {
                    Section { ReadinessRow(); StudySyncLine() }
                    Section("Recent") {
                        ForEach(Array(model.recent.dropFirst().prefix(5)), id: \.self) { r in Text("\(r.book) \(r.chapter)") }
                        RecentElsewhereRows()
                    }
                }
                await render(bits.environment(model), size: CGSize(width: 260, height: 300), name: "sidebar", into: URL(fileURLWithPath: dir))
            }
            #endif
        case "banner":
            #if os(macOS)
            if let dir = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"] {
                await render(VStack(spacing: 0) { AcrossDevicesBanner(); Spacer() }.environment(model), size: CGSize(width: 720, height: 140),
                             name: "banner", into: URL(fileURLWithPath: dir))
            }
            #endif
        default: break
        }
    }

    #if os(macOS)
    /// A view drawn in a window of its own off-screen (List and other AppKit-backed views draw
    /// there, as ImageRenderer's don't), light and dark.
    static func render<V: View>(_ view: V, size: CGSize, name: String, into dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for dark in [false, true] {
            let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10000, y: -10000), size: size), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
            host.frame = CGRect(origin: .zero, size: size)
            window.contentView = host
            window.layoutIfNeeded()
            try? await Task.sleep(for: .seconds(1.5))
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: dark ? "\(name)-dark.png" : "\(name).png"))
            }
            window.contentView = nil
        }
    }
    #endif
}
#endif
