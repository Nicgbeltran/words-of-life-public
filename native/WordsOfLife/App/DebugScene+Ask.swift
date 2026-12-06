import Foundation
import SwiftUI

#if DEBUG
/// Debug steps for Ask my notes (Model/AskMyNotes.swift), on a scratch store only (`WOL_STORE_DIR`):
///   askseed   made-up notes, a highlight and prayers to ask about: a sermon heard on rest with two
///             typed pages, a note and a highlight on Philippians 4:6 when the library has the
///             chapter (the Mac's, from the vault), two prayer requests and a note on something else
///   ask       opens Ask my notes; it asks `WOL_ASK` as he would (AskMyNotesSheet.onAppear)
/// With WOL_SNAPSHOT and WOL_ASK on the Mac: ask.png and ask-dark.png (the sheet with the answer
/// the chosen model gave), and labs.png (Settings › Labs with Ask my notes on).
extension DebugScene {
    static func askStep(_ step: String, _ model: AppModel) async -> Bool {
        switch step {
        case "draftseed":
            // Two pending drafts from Claude on a scratch study, so a test run (the button crawl,
            // 2026-10-20) can reach Drafts from Claude, which a fresh study never shows.
            guard Store.isScratch else {
                model.problem = "draftseed writes made-up drafts: it runs on a scratch store (WOL_STORE_DIR, sync off) only"
                return true
            }
            let a = model.actions
            for (book, chapter, verse, body) in [("Romans", 8, 28, "A seeded draft for a test run: who \"those who love God\" are, and what \"all things\" takes in."),
                                                 ("John", 3, 16, "A seeded draft for a test run: the giving here is the measure of the love.")] {
                let uid = "seed-draft-\(book)-\(chapter)-\(verse)".lowercased()
                guard a.draft(uid) == nil, let text = model.library.chapter(book, chapter),
                      let anchor = try? StudyActions.anchor(in: text, start: verse, end: verse) else { continue }
                let draft = Draft(uid: uid, kind: "new-note")
                draft.anchor = anchor
                draft.body = body
                draft.author = "Claude"
                draft.modelName = "claude-opus-5-5"
                draft.request = "a seeded draft for a test run on a scratch study"
                draft.status = "pending"
                draft.createdAt = .now
                model.context.insert(draft)
            }
            try? model.context.save()
            model.changed()
        case "askseed":
            guard Store.isScratch else {
                model.problem = "askseed writes made-up notes: it runs on a scratch store (WOL_STORE_DIR, sync off) only"
                return true
            }
            do {
                let a = model.actions
                let sermon = try a.startSermon(title: "Rest for the weary", speaker: "Pastor Ann", heldOn: Day.string(.now),
                                               passage: PassageRef(book: "Matthew", chapter: 11, verse: 28, endChapter: nil, endVerse: 30))
                try a.addPage(to: sermon, body: "Anxiety grows when I carry tomorrow today. Rest isn’t doing nothing: it’s trusting God with the outcome and doing today’s work.")
                try a.addPage(to: sermon, body: "Three habits for rest this week: pray before opening email, keep Sunday afternoon free, and name one worry to God each night before sleep.",
                              part: "study")
                if let chapter = model.library.chapter("Philippians", 4), let anchor = try? StudyActions.anchor(in: chapter, start: 6, end: 6) {
                    _ = try a.newNote(anchor, body: "When I’m anxious, turn the worry into a request and give thanks while asking. Peace follows the praying; it doesn’t wait for the problem to go.",
                                      tags: ["anxiety"])
                    _ = try a.highlight(anchor, color: "gold")
                }
                _ = try a.addPrayer(title: "Sam’s new job", body: "That Sam would rest in God’s timing and not be anxious about the interview on Friday.")
                _ = try a.addPrayer(title: "The church plant", body: "Wisdom for the elders about the building and the lease.")
                if let chapter = model.library.chapter("Genesis", 1), let anchor = try? StudyActions.anchor(in: chapter, start: 1, end: 1) {
                    _ = try a.newNote(anchor, body: "Creation shows order and goodness before anything goes wrong.")
                }
                model.changed()
            } catch {
                model.problem = "askseed: \(error)"
            }
        case "ask":
            model.askingNotes = true
        default:
            return false
        }
        return true
    }

    static func askHosted(_ model: AppModel, into dir: URL) async {
        #if os(macOS)
        guard let question = ProcessInfo.processInfo.environment["WOL_ASK"], !question.isEmpty else { return }
        model.askingNotes = false
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let pipeline = AskMyNotes(model: LocalModels.model(for: Labs.askModel()), search: StudyNotesSearch(model: model))
        let answer: AskAnswer
        do { answer = try await pipeline.ask(question) } catch {
            try? "\(error)".write(to: dir.appending(path: "ask-error.txt"), atomically: true, encoding: .utf8)
            return
        }
        try? "\(answer.outcome)\n\(answer.text)\ncited \(answer.cited.map(\.number))\nconsulted \(answer.consulted.map(\.number))\n\(answer.modelName)\n"
            .write(to: dir.appending(path: "ask.txt"), atomically: true, encoding: .utf8)
        // Labs pictured with Ask my notes on, in the debug copies' own preferences only.
        if !AppModel.keepsViewSettings { AppModel.viewDefaults.set(true, forKey: Labs.askMyNotesKey) }
        let pages: [(String, AnyView, CGSize)] = [
            ("ask", AnyView(AskMyNotesSheet(asked: (question, answer)).environment(model)), CGSize(width: 640, height: 700)),
            ("labs", AnyView(Form { LabsSettings() }.formStyle(.grouped)), CGSize(width: 440, height: 420)),
        ]
        for (name, view, size) in pages {
            for dark in name == "ask" ? [false, true] : [false] {
                let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10000, y: -10000), size: size), styleMask: [.borderless],
                                      backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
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
        #endif
    }
}
#endif
