import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#endif

#if DEBUG
/// Debug steps for the study aids (docs/newcomer-walkthrough.md ideas 36–44), kept apart from
/// DebugScene.swift:
///   chooser=column|compare|tab   draw the commentary chooser (rows) into chooser-<kind>.png
///   words=N:FROM-TO   select exact words of verse N (UTF-16 offsets in the verse)
///   wordstudy         draw the word study open in the sheet (word=…) into word-study.png (620 wide: two
///                     columns), word-study-wide.png (1000) and word-study-narrow.png (400: one column)
///   study-selection   open the word study of the selected words' Greek or Hebrew, as the selection bar's
///                     button does (what it and the words' menu offered: original.txt beside the snapshots)
///   pick-original     open the popover of the selected verses' Greek or Hebrew words
///   strip             draw the selected verses' study strip into strip.png
extension DebugScene {
    static var chooser: String?
    static var drawsWordStudy = false
    static var drawsStrip = false
    /// A Quote in note sheet to draw (`quote=SOURCE`).
    static var quoting: (Quotation, Daily.Passage)?

    /// True when the step was one of these.
    static func studyStep(_ step: String, _ model: AppModel) async -> Bool {
        switch step {
        case let c where c.hasPrefix("chooser="): chooser = String(c.dropFirst(8))
        case let w where w.hasPrefix("words="):
            let parts = w.dropFirst(6).split(separator: ":")
            guard let verse = parts.first.flatMap({ Int($0) }) else { return true }
            let range = parts.count > 1 ? parts[1].split(separator: "-").compactMap { Int($0) } : []
            model.selection = .init(start: verse, end: verse, startOffset: range.first, endOffset: range.last)
            model.revealToken += 1
        case "wordstudy": drawsWordStudy = true
        case "study-selection":
            let choices = model.originalChoices()
            let lines = ["original choices: " + (choices.map { c in "\(c.language) of \(c.label), selected “\(c.selected ?? "")”, may render: "
                + c.matches.map { "\($0.original) \($0.strong) v\($0.verse).\($0.position)" }.joined(separator: ", ") } ?? "none (chapter loaded: \(model.chapter != nil))"),
                         "menu: " + (model.selection.map { model.wordMenu(for: $0).map(\.title).joined(separator: " | ") } ?? "no selection")]
            if let dir = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"] {
                try? lines.joined(separator: "\n").write(to: URL(fileURLWithPath: dir).appending(path: "original.txt"), atomically: true, encoding: .utf8)
            }
            if let w = choices?.matches.first { model.study(w) }
        case "pick-original": model.pickingOriginal = true
        case "strip": drawsStrip = true
        case "sermonink":
            // A note on 8:28 with a long handwritten page (made-up strokes), saved as the drawing box saves.
            model.drawing = nil
            model.editing = nil
            model.selection = .init(start: 28, end: 28)
            if let anchor = model.selectedAnchor(), model.newNote(on: anchor) {
                model.editorText = "Summary typed on the Mac: God works all things for good for those who love Him."
                model.drawing = .init()
                _ = model.finishDrawing(studySermonPage)
            }
        case "typednote":
            // A typed note on 8:28, saved, with no handwriting: a quotation goes into its words (into
            // a note with a drawing it goes on the page, since 2f33b4a).
            model.drawing = nil
            model.editing = nil
            model.selection = .init(start: 28, end: 28)
            if let anchor = model.selectedAnchor(), model.newNote(on: anchor) {
                model.editorText = "Summary typed on the Mac: God works all things for good for those who love Him."
                model.save()
            }
        case "handwriting":
            // The newest note with a drawing, read beside the text.
            let notes = model.actions.fetch(Note.self).filter { $0.deletedAt == nil && !DrawingFormat.references(in: model.actions.body($0)).isEmpty }
            if let note = notes.max(by: { $0.createdAt < $1.createdAt }) { model.readHandwriting(note: note.uid) }
        case let q where q.hasPrefix("quote="), let q where q.hasPrefix("quote-add="):
            // The commentary's first note on the selection: its Quote in note sheet drawn, or added to the open note.
            let id = String(q.drop { $0 != "=" }.dropFirst())
            guard let s = model.selection,
                  let work = model.commentaries(model.location.book, model.location.chapter, s.start, s.end).first(where: { $0.source.id == id }),
                  let c = work.comments.first(where: { !$0.earlier }) else { return true }
            let quotation = Quotation(words: c.text, work: work.source.name,
                                      place: Quotation.place(book: model.location.book, chapter: model.location.chapter, verse: c.verse, last: c.last))
            if q.hasPrefix("quote-add=") {
                var trimmed = quotation
                trimmed.words = String(c.text.prefix(160))
                model.addQuotation(trimmed, newNoteOn: Daily.Passage(book: model.location.book, chapter: model.location.chapter, start: s.start, end: s.end))
            } else {
                quoting = (quotation, Daily.Passage(book: model.location.book, chapter: model.location.chapter, start: s.start, end: s.end))
            }
        case "discard":
            // A note left unsaved by an earlier run (recovered at launch) put back as saved.
            model.discardChanges()
        case "formatted":
            // The open note's words with each kind of formatting, typed through the editor's binding (not saved).
            if model.editing != nil {
                let drawings = DrawingFormat.references(in: model.editing?.body ?? "").indices.map { "[✎ drawing \($0 + 1)]" }
                model.editorText = "Typed on the Mac with **bold words**, *italic words* and ==a highlight==, as they will read.\n\n"
                    + drawings.joined(separator: "\n\n") + "\n\nA last line after the drawing."
            }
        case let z where z.hasPrefix("inkzoom="):
            if let zoom = Double(z.dropFirst(8)) {
                if restoreOnQuit["handwritingZoom"] == nil { restoreOnQuit["handwritingZoom"] = .some(UserDefaults.standard.object(forKey: "handwritingZoom")) }
                AppModel.viewDefaults.set(zoom, forKey: "handwritingZoom")
            }
        default: return false
        }
        return true
    }

    /// The study aids' renders, after the usual ones.
    static func studySnapshot(_ model: AppModel, into dir: URL) {
        var lines: [String] = []
        let book = model.location.book, chapter = model.location.chapter
        let chapterLabel = book == "Psalms" ? "Psalm \(chapter)" : "\(book) \(chapter)"
        let verses = model.selection.map { ($0.start, $0.end) } ?? model.readingVerse.map { ($0, $0) }
        let versesLabel = verses.map { "\(chapter):\($0.0)" + ($0.1 != $0.0 ? "–\($0.1)" : "") }
        if let kind = chooser {
            let choices: [SourceChoice]
            if kind == "tab", let s = model.selection {
                choices = SourceChoice.forVerses(model.commentaries(book, chapter, s.start, s.end), groups: model.openLibrary.commentaryGroups)
            } else {
                choices = model.columnChoices(book: book, chapter: chapter, start: verses?.0, end: verses?.1)
                    .filter { kind != "compare" || !model.besideColumns.contains($0.id) }
            }
            let scope: SourceChoice.Scope = kind == "tab" ? .verses : .chapter
            lines.append("chooser \(kind) on \(versesLabel ?? chapterLabel): \(choices.count) choices; "
                         + choices.prefix(12).map { "\($0.short): \($0.reachText(chapter: chapterLabel, verses: versesLabel))" }.joined(separator: " | "))
            render("chooser-\(kind)", VStack(alignment: .leading, spacing: 8) {
                Text(kind == "compare" ? "Compare with a second commentary" : kind == "tab" ? "Commentary on \(versesLabel ?? "")" : "Commentary beside the text")
                    .font(.headline)
                Text("Each says what it has on \(versesLabel ?? chapterLabel), counted from its own notes.").font(.caption).foregroundStyle(.secondary)
                SourceChooserRows(chapterLabel: chapterLabel, versesLabel: versesLabel, choices: choices,
                                  current: kind == "compare" ? [] : Array(model.besideColumns.prefix(1)),
                                  suggested: nil, scope: scope, search: "", choose: { _ in })
                Spacer(minLength: 0)
            }.padding(14), model: model, width: 440, height: 1500, into: dir)
        }
        if drawsStrip, let s = model.selection {
            let verseWords = model.reference.verseWords(book: book, chapter: chapter, start: s.start, end: s.end)
            let quote = s.startOffset != nil ? model.selectedAnchor()?.quote : nil
            let found = quote.map { q in
                WordMatch.match(selected: q, words: verseWords.flatMap(\.words),
                                bsb: WordMatch.bsbIndex(model.openLibrary.bsbInterlinear(book: book, chapter: chapter, start: s.start, end: min(s.end, s.start + 2))))
            }
            lines.append("selected words: \(quote ?? "-"); matches " + (found?.matches.map { m in
                "\(verseWords.flatMap(\.words).first { $0.id == m.id }?.original ?? m.id)=\(m.english.joined(separator: "+")) [\(m.via.joined(separator: ", "))]"
            }.joined(separator: " | ") ?? "-") + "; unmatched \(found?.unmatched.joined(separator: ", ") ?? "-")")
            let matched = Set(found?.matches.map(\.id) ?? [])
            render("strip", VStack(alignment: .leading, spacing: 10) {
                VerseStudyStrip(jump: { _ in })
                if let quote, let found { WordMatchBox(selected: quote, found: found, verses: verseWords) }
                ForEach(verseWords, id: \.verse) { v in
                    FlowLayout { ForEach(v.words) { WordChip(word: $0, matched: matched.contains($0.id)) } }
                }
                Spacer(minLength: 0)
            }.padding(14), model: model, width: 440, height: 700, into: dir)
        }
        if !lines.isEmpty {
            let file = dir.appending(path: "summary.txt")
            let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            try? (old + "\n" + lines.joined(separator: "\n")).write(to: file, atomically: true, encoding: .utf8)
        }
    }

    #if os(macOS)
    /// A view drawn as a window draws it (lists and AppKit text included, which ImageRenderer
    /// leaves blank), off-screen, light and dark: for sheets the window render leaves out.
    static func renderHosted<V: View>(_ name: String, _ view: V, model: AppModel, size: CGSize, into dir: URL) async {
        for dark in [false, true] {
            let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10000, y: -10000), size: size), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let host = NSHostingView(rootView: view.environment(model)
                .defaultAppStorage(AppModel.viewDefaults).tint(Theme.accent).background(Theme.deskStyle))
            host.frame = CGRect(origin: .zero, size: size)
            window.contentView = host
            window.layoutIfNeeded()
            try? await Task.sleep(for: .seconds(1.5))
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: "\(name)\(dark ? "-dark" : "").png"))
            }
            window.contentView = nil
        }
    }
    #endif

    /// Renders that need a window (macOS), before the app quits: the word study sheet.
    static func studyHosted(_ model: AppModel, into dir: URL) async {
        #if os(macOS)
        if drawsWordStudy, let item = model.studying {
            await renderHosted("word-study", NavigationStack { ReferencePage(item: item, at: model.studyingAt, close: {}) }, model: model,
                               size: CGSize(width: 620, height: 2600), into: dir)
            // The redesign's two columns as the Mac's sheet opens (980 wide), and one column as a
            // narrow study column or an iPhone has it.
            await renderHosted("word-study-wide", NavigationStack { ReferencePage(item: item, at: model.studyingAt, close: {}) }, model: model,
                               size: CGSize(width: 1000, height: 1900), into: dir)
            await renderHosted("word-study-narrow", NavigationStack { ReferencePage(item: item, at: model.studyingAt, close: {}) }, model: model,
                               size: CGSize(width: 400, height: 3000), into: dir)
        }
        // All days (lane plan-all-days): `WOL_PLAN_DAYS=1` draws the first live calendar plan's row and its sheet.
        if ProcessInfo.processInfo.environment["WOL_PLAN_DAYS"] != nil,
           let plan = model.actions.fetch(ReadingPlan.self).first(where: { $0.removedAt == nil && Daily.calendars.contains($0.kind) }) {
            let schedule = ReadingSchedule(plan: plan, skipped: [])
            let status = Daily.status(plan, today: model.today, reads: model.actions.readDays(), chapters: [:], schedule: schedule)
            await renderHosted("plan-row", PlanRow(status: status, schedule: schedule).padding().frame(width: 700), model: model,
                               size: CGSize(width: 700, height: 520), into: dir)
            await renderHosted("plan-all-days", PlanDaysSheet(status: status, schedule: schedule), model: model,
                               size: CGSize(width: 620, height: 1100), into: dir)
            await renderHosted("plan-all-days-narrow", PlanDaysSheet(status: status, schedule: schedule), model: model,
                               size: CGSize(width: 390, height: 1100), into: dir)
        }
        if let (quotation, passage) = quoting {
            await renderHosted("quote-sheet", QuotationSheet(quotation: quotation, passage: passage), model: model,
                               size: CGSize(width: 560, height: 520), into: dir)
        }
        #endif
    }

    /// A long sermon page of made-up handwriting: a heading in a text box, lines of looping
    /// "words" with pressure rising and falling, a marker under one, a circled word and an arrow.
    static var studySermonPage: DrawingData {
        var strokes: [DrawingData.Stroke] = []
        var seed: UInt64 = 7
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 33) / Double(1 << 31)
        }
        for line in 0..<22 {
            let y = 260 + Double(line) * 96
            var x = 70.0 + (line % 5 == 0 ? 0 : 40)
            while x < 880 {
                let length = min(50 + next() * 120, 940 - x)
                var points: [[Double]] = []
                let loops = Int(length / 14)
                for i in 0...(loops * 8) {
                    let t = Double(i) / Double(loops * 8)
                    let px = x + t * length
                    let py = y - abs(sin(t * .pi * Double(loops))) * (18 + next() * 10) + (next() - 0.5) * 3
                    points.append([px, py, 0.35 + 0.5 * sin(t * .pi)])
                }
                strokes.append(.init(tool: "pen", color: line % 7 == 3 ? "blue" : "ink", size: 3.5, points: points))
                x += length + 22 + next() * 18
            }
        }
        strokes.append(.init(tool: "marker", color: "gold", size: 20, points: [[70, 268, 0.5], [520, 268, 0.5]]))
        var circle: [[Double]] = []
        for i in 0...40 {
            let a = Double(i) / 40 * 2.1 * .pi
            circle.append([640 + cos(a) * 95, 640 + sin(a) * 34, 0.5])
        }
        strokes.append(.init(tool: "pen", color: "red", size: 3, points: circle))
        strokes.append(.init(tool: "pen", color: "red", size: 3, points: [[700, 680, 0.5], [800, 860, 0.6], [780, 840, 0.6], [800, 860, 0.6], [770, 858, 0.6]]))
        var heading = DrawingData.Text(x: 70, y: 70, width: 760, size: 40, color: "ink", text: "Sunday sermon · made-up notes for a check")
        heading.bold = true
        return DrawingData(height: 2500, paper: "lined", strokes: strokes, texts: [heading])
    }

    /// Off-screen, light and dark, as DebugScene.snapshot's renders.
    static func render<V: View>(_ name: String, _ view: V, model: AppModel, width: CGFloat, height: CGFloat, into dir: URL) {
        for dark in [false, true] {
            let framed = view.environment(model).frame(width: width, height: height, alignment: .top).clipped()
                .background(dark ? Color.black : Color.white)
                .environment(\.colorScheme, dark ? .dark : .light)
            let renderer = ImageRenderer(content: framed)
            renderer.scale = 2
            #if os(macOS)
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
            #else
            guard let png = renderer.uiImage?.pngData() else { continue }
            #endif
            try? png.write(to: dir.appending(path: "\(name)\(dark ? "-dark" : "").png"))
        }
    }
}
#endif
