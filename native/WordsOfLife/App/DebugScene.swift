import CoreText
import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#endif

#if DEBUG
/// Debug builds only: `WOL_DEMO` sets up a scene at launch so a test copy (with `WOL_STORE_DIR`
/// on a scratch folder) can be checked by screenshot without driving the pointer.
///   web      import the web export at WOL_WEB_ARCHIVE
///   note     open WOL_DEMO_PLACE (default Romans 8), select the words of verse 1, start a note
///   drawing  as note, then open the drawing box with a sample written line
///   open     open the newest note in the chapter
///   wait     two seconds;  insert  press Insert in the open drawing box;  save  save the note
///   open-last-leaf  the leaf written in last, its last page, in the drawing box
///   add-to-note  Add to note with the selection;  close-note  close the saved note, still written into;  reveal  scroll to the selection
///   select=N select verse N (select=A-B verses A to B);  handwrite=A-B  Write by hand on verses A to B (each on the page);  highlight=N:COLOR  highlight verse N;  vault  open the first Obsidian vault document citing the selection
///   meaning=words  search the vault by meaning (Ollama), into summary.txt
///   bymeaning=words  search the notes and the Bible by meaning (Ollama), into summary.txt
///   tab=fathers    the open library tab under the notes (compare, commentary, fathers, topics,
///                  dictionary, confessions, parallels)
///   sermontabs=N[:SOURCE]  the first N sermons (of SOURCE, "Gospel in Life") each in a tab of its own
///   library=page   open a library page (tab, tab:KIND, tab:beside for the Library tab), topic:ID, article:ID, creed:ID[:ITEM], intro:BOOK:SOURCE,
///                  domain:G:CODE, sermon:ID[:PARA], maps, hymns, hymn:TITLE, picture[:ID];  word=G25  open a word study
///   mcheyne / mcheyne-january  start M'Cheyne's calendar (into summary.txt with the other plans)
///   beside=a+b     open the commentary beside the text with these columns;  reading=N  the verse it follows
///   vault-import   open Bring your own writing in;  bring-in  bring every document in
///   guide=theme    the Topic Guide into summary.txt;  save-study  keep its first passages and topic as a study
///   drafts         open Drafts from Claude;  accept-draft / edit-draft / dismiss-draft  the newest waiting draft
///   parallel=BSB   draw the chapter with that translation (or LXX) under each verse, into reader-beside.png
///   bible=ESV      the page in that Bible (NASB95 marks by verse; BibleSwitcher.swift);  under=NASB95  under each verse
///                  (this run only: the reader's saved options aren't touched)
///   interlinear=english[:ribbon|:inline]  the Greek and Hebrew (off, original, english) for this run only;
///                  interlinear-rows=all|original,translit,…  English order's rows;  sympathy=V:P  light that word
///                  (verse V, STEPBible position P) and its partners (Model/Interlinear.swift)
///   sermons-meaning=words  Spurgeon's sermons by meaning (Ollama), into summary.txt
///   pick=text      open the passage picker with this in its field ("pick=hag 2:"), for a screenshot;
///                  picktab=contents (or recent, bookmarks) before it opens on that tab
///   search=words   open Search the Bible with this searched (by meaning above it, where that runs)
///   vaultdoc=words open the vault document these words find first
///   readbook=RESOURCE[@KEY@NUMBER][#P]  open a book in the reader's tabs ("book:institutes",
///                  "vault:Desiring God (Piper)", "commentary:matthew-henry@John@3"), at paragraph P;
///                  bookbeside=RESOURCE  the same, beside the Bible;  biblebeside=0|1  the Bible beside it
///   booksel=P[:FROM-TO]  select words of paragraph P in the book showing;  booknote  a note on them
///   bookmark=COLOR  highlight them;  bookscroll=P  the book read at paragraph P (the Bible follows
///                  when linked);  bookref=N  click the book's Nth reference;  booklink=0|1  unlink or link it
///   bookpaged=0|1  the Paged view;  bookturn=N  turn N pages (negative: back);
///   bookpage=next|previous  turn the page;  booktext=N  the book's text size;  biblescroll=N  the Bible to verse N
///   sermon-demo  two sermons he heard, with pages, points and cited passages (scratch store only);
///                sermon=WORDS|first  open one's page;  sermon-new, sermon-shelf, sermon-hand,
///                sermon-type=PART, sermon-refonly, sermon-search=WORDS (App/SermonModel.swift)
///   title=TEXT     the open note's title, as typed;  kind=typed|handwritten|mixed  All notes by kind;
///   back           Back from the last jump (to the line that was at the top);  spot=V[+O]  the reader's
///                  top line as if scrolled there (verse V, O characters in);  topline=V[+O]  the reader
///                  scrolled so that line is at its very top (in WOL_MAC_THEN: a pinned gloss)
///   sermon-cite=REF  cite a passage in the sermon you're in (its verses marked in the chapter)
///   handwritten=A/B  a note on the chapter with these lines written as pen strokes (handwriting
///                  search; `WOL_HANDWRITING_DELAY=0` reads it at once)
///   walkthrough    begin Try one verse;  walkthrough-next  move it on past what's done;
///   walkthrough-peek  as if a related passage was looked at
///   export[=FORMAT]  the handwriting export sheet (DebugScene+Export.swift)
///   original=QUERY  Search the Greek and Hebrew open on QUERY (DebugScene+OriginalSearch.swift)
///   sermonboxtall  (Mac) a sermon's page as long and as full as WOL_BENCH_HEIGHT, WOL_BENCH_BOXES and WOL_BENCH_WORDS
///                  say, written as a leaf page and opened in the box (DebugScene+TallBench.swift; scratch store only)
///   seed-page      the chapter made a well-used one (highlights, ink, room, margin, notes) for profiling a
///                  save (DebugScene+SeedPage.swift; scratch store only)
/// `WOL_HINTS=show` (or tip names, `toolbar`) shows the first-use tips, which a scratch run
/// otherwise starts with put away; `WOL_BUTTON_NAMES=1` the toolbar's names (Model/Hints.swift).
/// `WOL_CHAPTER_MAP=top|side|off` and `WOL_GLOSSES=0|1` set the reader page's chapter map and the
/// glosses beside the verses for the run, whatever Reader options keep (ChapterMap.swift's
/// PageChoices; the thread shows only where the page is wide enough: `WOL_MAC_WINDOW=1900x1000`
/// with the commentary closed, `biblescroll=N` to read on, `select=N` for a selection).
/// `WOL_MAC_TOOLBAR=1` draws the Mac window with its title bar and toolbar; `WOL_MAC_THEN=steps`
/// takes these steps once the window is laid out, before it's drawn.
/// `WOL_SNAPSHOT=<dir>` then writes off-screen renders and summary.txt there, and quits.
/// `WOL_WINDOW=<w>x<h>[,<w>x<h>…]` (iOS) lays the app out at that window size, or each in turn.
@MainActor
enum DebugScene {
    /// What a `meaning=` step found, for summary.txt.
    static var found: [String] = []
    /// What a `guide=` step found.
    static var guided: TopicGuide.Result?
    /// A `parallel=` step's translation, drawn under each verse for this run only.
    static var parallel = ""
    /// Preferences a scratch run changed, as they were, put back as it quits (`bookpaged=`).
    static var restoreOnQuit: [String: Any?] = [:]

    static func putBackPreferences() {
        for (key, value) in restoreOnQuit {
            if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }

    static func run(_ model: AppModel) {
        let env = ProcessInfo.processInfo.environment
        guard env["WOL_DEMO"] != nil || env["WOL_WORD_POPUP"] != nil else { return }
        let steps = env["WOL_DEMO"]?.split(separator: ",").map(String.init) ?? []
        // A scene starts on the Bible (a book reopened from an earlier run would stand in front of it).
        model.tab = nil
        // Search's Sermons scope, open on these words (lane sermon-search).
        if let words = env["WOL_SERMON_SEARCH"] { model.sermonSearch = .init(query: words) }
        // The chapter after the last space, so "1 Peter 1" opens 1 Peter (it opened nothing before).
        let place = env["WOL_DEMO_PLACE"] ?? "Romans 8"
        if let space = place.lastIndex(of: " "), let n = Int(place[place.index(after: space)...]) {
            model.location = .init(book: String(place[..<space]), chapter: n)
        }
        Task { @MainActor in
            for step in steps { await perform(step, model) }
            if let wanted = env["WOL_WORD_BESIDE"] { showWordBeside(wanted, model) }
            // Same hook on Mac and iPad; WOL_WINDOW supplies screenshot sizes on iPad.
            if let strong = env["WOL_WORD_POPUP"], !AppModel.keepsViewSettings {
                model.study(strong, original: "", at: WordAt(book: model.location.book,
                            chapter: model.location.chapter, verse: model.selection?.start ?? 1))
            }
            #if os(macOS)
            // The whole window drawn off-screen (no window shown, nothing takes focus): AppKit's
            // text views draw there, as ImageRenderer can't.
            if let dir = env["WOL_SNAPSHOT"], let size = env["WOL_MAC_WINDOW"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
                await renderWindow(model, size: CGSize(width: size[0], height: size[1]), into: URL(fileURLWithPath: dir))
            }
            #endif
            if let dir = env["WOL_SNAPSHOT"] {
                await studyHosted(model, into: URL(fileURLWithPath: dir))  // DebugScene+Study.swift
                await syntaxHosted(model, into: URL(fileURLWithPath: dir))  // DebugScene+Syntax.swift
                await laneGHosted(model, into: URL(fileURLWithPath: dir))  // DebugScene+LaneG.swift
                await markKindHosted(model, into: URL(fileURLWithPath: dir))  // DebugScene+MarkKind.swift
                await facsimileHosted(model, into: URL(fileURLWithPath: dir))  // DebugScene+Facsimiles.swift
                await languageHosted(model, into: URL(fileURLWithPath: dir))  // DebugScene+Language.swift
                await dailyContentHosted(model, into: URL(fileURLWithPath: dir))  // DebugScene+Daily.swift
                await exportHosted(model, into: URL(fileURLWithPath: dir))  // DebugScene+Export.swift
                await variantsHosted(model, into: URL(fileURLWithPath: dir))  // DebugScene+Variants.swift
                await atlasHosted(model, into: URL(fileURLWithPath: dir))  // DebugScene+Atlas.swift
                await selectHosted(model, into: URL(fileURLWithPath: dir))  // DebugScene+Select.swift
                await studyColumnHosted(model, into: URL(fileURLWithPath: dir))  // DebugScene+StudyColumn.swift
                await askHosted(model, into: URL(fileURLWithPath: dir))  // DebugScene+Ask.swift
                await originalSearchHosted(model, into: URL(fileURLWithPath: dir))  // DebugScene+OriginalSearch.swift
                await compareHosted(model, into: URL(fileURLWithPath: dir))  // DebugScene+Compare.swift
                await passageLinksHosted(model, into: URL(fileURLWithPath: dir))  // DebugScene+PassageLinks.swift
                try? await Task.sleep(for: .seconds(1))
                snapshot(model, into: URL(fileURLWithPath: dir))
                putBackPreferences()
                exit(0)
            }
        }
    }

    /// `WOL_WORD_BESIDE=14:conformed`: that word of the chapter at the top of the column beside the
    /// text (decision 108), as a tap there puts it, for a window's picture (`WOL_MAC_WINDOW`).
    static func showWordBeside(_ wanted: String, _ model: AppModel) {
        let parts = wanted.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let verse = Int(parts[0]), let chapter = model.chapter else { return }
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: model.fontSize, dark: false)
        guard let range = layout.verseRanges[verse] else { return }
        let at = (layout.text.string as NSString).range(of: String(parts[1]), options: [], range: range)
        guard at.location != NSNotFound, let spot = layout.word(at: at.location), let info = model.wordCard(spot) else { return }
        model.besideOpen = true
        model.wordBeside = WordBeside(info: info, controls: WordCardControls(move: { _ in }, close: {}))
    }

    static func perform(_ step: String, _ model: AppModel) async {
            #if os(macOS)
            // Each step but a pause or a mark is a click: the idle time runs from it (UserActivity.demoInput).
            if !step.hasPrefix("pause="), !step.hasPrefix("mark=") { UserActivity.demoInput = .now }
            #endif
            if await handwritingFindingStep(step, model) { return }
            if await studyStep(step, model) { return }  // DebugScene+Study.swift
            if await syntaxStep(step, model) { return }  // DebugScene+Syntax.swift
            if await laneGStep(step, model) { return }  // DebugScene+LaneG.swift
            if await markKindStep(step, model) { return }  // DebugScene+MarkKind.swift
            if await facsimileStep(step, model) { return }  // DebugScene+Facsimiles.swift
            if await languageStep(step, model) { return }  // DebugScene+Language.swift
            if await prayerStep(step, model) { return }  // DebugScene+Prayer.swift
            if await dailyContentStep(step, model) { return }  // DebugScene+Daily.swift
            if await askStep(step, model) { return }  // DebugScene+Ask.swift
            if exportStep(step, model) { return }  // DebugScene+Export.swift
            if await variantsStep(step, model) { return }  // DebugScene+Variants.swift
            if await atlasStep(step, model) { return }  // DebugScene+Atlas.swift
            if await boardZonesStep(step, model) { return }  // DebugScene+BoardZones.swift
            if await penGestureStep(step, model) { return }  // PenGestureDebug.swift
            if await studyColumnStep(step, model) { return }  // DebugScene+StudyColumn.swift
            if await originalSearchStep(step, model) { return }  // DebugScene+OriginalSearch.swift
            if await compareStep(step, model) { return }  // DebugScene+Compare.swift
            if await passageStep(step, model) { return }  // DebugScene+PassageLinks.swift
            if await besideTabsStep(step, model) { return }  // DebugScene+BesideTabs.swift
            if await writingStep(step, model) { return }  // w1-writing: DebugScene+Writing.swift
            if await historyStep(step, model) { return }
            if parkedStudyStep(step, model) { return }
            if await seedPageStep(step, model) { return }  // DebugScene+SeedPage.swift
            if await lessonStep(step, model) { return }  // DebugScene+Lesson.swift (lane w1-lesson)
            // On the iPad too: SpeedUITests' journal tests seed five years of days with it in the simulator. It sat in
            // the Mac's block below, so the seed never ran there and both tests waited out their twenty minutes
            // (the first timing step with them, 2026-12-05).
            if await journalStep(step, model) { return }  // DebugScene+Journal.swift (lane journal: years of days, seeded)
            #if os(macOS)
            if await tabDragStep(step, model) { return }  // DebugScene+TabDrag.swift
            if await toolbarPocketStep(step, model) { return }  // DebugScene+ToolbarPocket.swift
            if await tallPageStep(step, model) { return }  // DebugScene+TallBench.swift
            #endif
            switch step {
            case "web": model.importWeb()
            case "note", "drawing":
                // A drawing or note recovered from an earlier run would refuse the new one. Since lane w1-launch-sermon
                // a page recovered at launch waits for the hold's end and refuses a new note until then (LaunchBox.swift),
                // so the scene lets it show first and then replaces it, as it did when the recovered box opened at launch.
                await model.afterLaunchHold()
                model.drawing = nil
                model.editing = nil
                model.selection = .init(start: 1, end: 1, startOffset: 23, endOffset: 38)
                if let anchor = model.selectedAnchor() {
                    model.newNote(on: anchor)
                    // Typed through the editor's own binding, as a keyboard would.
                    model.editorText = "Not reduced condemnation — **none**. Written in the native app."
                }
                if step == "drawing" { model.drawing = .init(replacing: nil, initial: sample) }
            // A saved note on the whole chapter holding a long handwritten page (a heading in a
            // text box, then a sermon's worth of lines), for the note cards' previews.
            case "sermonboxseed":
                // As the scroll wrote it, a stroke at a time (the checklist's "ink is where it was drawn").
                if let sermon = try? model.actions.startSermon(title: "Written on the scroll", heldOn: model.today) {
                    for y in [20.0, 40.0, 60.0] {
                        _ = try? model.actions.writeSermonLeaf(sermon, drop: "start", anchor: nil,
                            stroke: DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[200, y, 0.5], [600, y + 10, 0.7]]))
                    }
                    model.openSermonBox(sermon)
                }
            case "sermonbox":
                // A sermon in its tab, as the Sermon button opens it (lane sermon-box).
                model.sermonButton()
            case "sermonpage":
                model.drawing = nil
                model.editing = nil
                model.noteOnChapter()
                do {
                    let saved = try model.actions.saveDrawing(sermonPage)
                    // As Insert puts a drawing in the note (the editor's text holds placeholders).
                    if var e = model.editing {
                        e.body = DrawingFormat.appending(saved.uid, to: e.body)
                        model.editing = e
                    }
                    model.save()
                } catch {
                    model.problem = "sermonpage: \(error)"
                }
            // As the sidebar's Notes row opens it. Only setting the flag drew nothing while the column was shut, so a
            // tour read All notes as free or as dear by how the last window had been left (2026-11-08).
            case "allnotes": model.editing = nil; model.showAllNotes()
            // Lane F (docs/native-plan.md, "Finding things later"): the open note's title as typed;
            // All notes by kind (typed, handwritten, mixed); Back from the last jump.
            case let t where t.hasPrefix("title="): model.editingTitle = String(t.dropFirst(6))
            case let k where k.hasPrefix("kind="):
                model.editing = nil
                model.showingAll = true
                model.filter.content = String(k.dropFirst(5))
            case "back": model.goBack()
            // Try one verse begun, and the step it's at moved on (Walkthrough.swift).
            case "walkthrough": model.startWalkthrough()
            case "walkthrough-next": model.advanceWalkthrough()
            case "walkthrough-peek": model.walkthroughSawPeek()
            // A saved note on the whole chapter holding these lines written by hand ("/" between
            // lines), for handwriting search (with WOL_HANDWRITING_DELAY=0 it's read at once).
            case let h where h.hasPrefix("handwritten="):
                model.drawing = nil
                model.editing = nil
                model.noteOnChapter()
                do {
                    let saved = try model.actions.saveDrawing(traced(h.dropFirst(12).split(separator: "/").map(String.init)))
                    if var e = model.editing {
                        e.body = DrawingFormat.appending(saved.uid, to: e.body)
                        model.editing = e
                    }
                    model.save()
                    model.editing = nil
                } catch {
                    model.problem = "handwritten: \(error)"
                }
            // The reader's top line as if read there (the off-screen render has no window to scroll).
            case let s where s.hasPrefix("spot="):
                let parts = s.dropFirst(5).split(separator: "+").compactMap { Int($0) }
                if let verse = parts.first { model.readerScrolled(to: .init(verse: verse, offset: parts.count > 1 ? parts[1] : 0)) }
            // The reader scrolled so the line holding character O of verse V is at its very top, as
            // Back does (a verse partly above the edge pins its gloss; best in WOL_MAC_THEN).
            case let s where s.hasPrefix("topline="):
                let parts = s.dropFirst(8).split(separator: "+").compactMap { Int($0) }
                if let verse = parts.first {
                    model.bibleSpot = .init(verse: verse, offset: parts.count > 1 ? parts[1] : 0)
                    model.bibleSpotToken += 1
                }
            // All notes narrowed by these words (or a reference), as typed in its field.
            case let q where q.hasPrefix("notesquery="):
                model.editing = nil
                model.showingAll = true
                model.filter.query = String(q.dropFirst(11))
            // A saved note on verse N of the chapter: the whole verse, or `note-on=N:FROM-TO` its
            // words at those UTF-16 offsets; left open in the editor.
            case let n where n.hasPrefix("note-on="):
                model.drawing = nil
                model.editing = nil
                let parts = n.dropFirst(8).split(separator: ":")
                let range = parts.count > 1 ? parts[1].split(separator: "-").compactMap { Int($0) } : []
                if let first = parts.first, let v = Int(first) {
                    model.selection = .init(start: v, end: v, startOffset: range.count == 2 ? range[0] : nil, endOffset: range.count == 2 ? range[1] : nil)
                    if let anchor = model.selectedAnchor() {
                        model.newNote(on: anchor)
                        model.editorText = range.count == 2 ? "On these words of verse \(v)." : "On the whole of verse \(v)."
                        model.save()
                    }
                }
            // The newest page of a sermon with other pages, open in the editor (after sermon-demo).
            case "open-page":
                let pages = model.actions.fetch(Note.self).filter { $0.anchor.isSermonPage && $0.deletedAt == nil }
                let resources = Dictionary(grouping: pages, by: \.resource)
                if let page = pages.filter({ (resources[$0.resource]?.count ?? 0) > 1 }).max(by: { $0.createdAt < $1.createdAt }) { model.open(page) }
            case "open":
                if let note = model.notesInChapter().max(by: { $0.createdAt < $1.createdAt }) { model.open(note) }
            // Add a Book… with a file (lane own-books; the system's file picker can't be driven):
            // ownbook=<path> opens the Library and reads it; ownbook-add waits for the read, then adds it.
            case let n where n.hasPrefix("ownbook="):
                model.openLibrary()
                model.addBook(from: URL(fileURLWithPath: String(n.dropFirst(8))))
            case "ownbook-add":
                for _ in 0..<600 where model.ownBookAdding?.phase != .ready { try? await Task.sleep(for: .milliseconds(100)) }
                model.confirmAddBook()
            case "save": model.save()
            case "add-to-note": model.addSelectionToNote()
            // The leaf written in last, its last page, in the drawing box (a by-hand speed probe of Add
            // to note on a full page: MarginProbeUITests).
            case "open-last-leaf":
                let leaves = model.actions.fetch(WritingLeaf.self).filter { $0.removedAt == nil && $0.boardUID == nil }
                if let leaf = leaves.max(by: { $0.updatedAt < $1.updatedAt }) {
                    model.openLeaf(leaf, page: model.actions.leafPages(leaf).last?.0)
                }
            case "reveal": model.revealToken += 1
            // The editor closes and the note stays written into, as a relaunch restores it on its
            // chapter (closing the editor itself ends it since decision 1a, lane ni-editor).
            case "close-note": let kept = model.writingInto; model.drawing = nil; model.editing = nil; model.writeInto(kept)
            case "wait": try? await Task.sleep(for: .seconds(2))
            // A tour timed by SpeedMeter (lane speed-audit): a named moment in its log, and a pause of
            // S seconds with nothing asked of the app ("mark=next-chapter,goto=Romans 9,pause=1.5").
            case let m where m.hasPrefix("mark="):
                SpeedMeter.mark(String(m.dropFirst(5)))
                // Beside the mark: whether the context holds unsaved edits (every kept read is off while it
                // does) and the counts of the reads the tour watches.
                // Whether the window was on screen: AppKit skips a covered window's drawing, so a tour behind other windows reads fast.
                #if os(macOS)
                let onScreen = "windowOnScreen=\(NSApp.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) }) appActive=\(NSApp.isActive) "
                #else
                let onScreen = ""
                #endif
                SpeedMeter.note("state " + String(m.dropFirst(5)) + " " + onScreen + "hasChanges=\(model.actions.context.hasChanges) "
                    + ["leafIndexBuilt", "writingChangesFetched", "leafPageBuilds", "leafCacheKeptThroughNotes", "trashedRead", "pageWritingBlocksWorkedOut", "frontTaskRan", "frontTaskRanHidden", "questionsScanned", "snapshotPaced"]
                        .map { "\($0)=\(ReaderWork.count(of: $0))" }.joined(separator: " "))
            case let p where p.hasPrefix("pause="): try? await Task.sleep(for: .seconds(Double(p.dropFirst(6)) ?? 1))
            // Presses Insert in the open drawing box: the canvas's strokes are converted and saved.
            case "insert": model.activeDrawing?.insert?()
            case let go where go.hasPrefix("goto="): model.goTo(String(go.dropFirst(5)))
            // The vault document found first by these words, open in its sheet (its pictures too).
            case let d where d.hasPrefix("vaultdoc="):
                if let card = model.vault.search(String(d.dropFirst(9)), most: 1).first { model.vaultOpening = .init(id: card.id, at: nil) }
            // Search the Bible open with this searched (and, where it runs, the notes and verses by meaning above).
            case let s where s.hasPrefix("search="):
                model.searchQuery = String(s.dropFirst(7))
                model.searching = true
            // The passage picker open with this text in its field ("pick=hag 2:"; "pick=" for none).
            case let pick where pick.hasPrefix("pick="):
                model.pickingText = String(pick.dropFirst(5))
                model.pickPassage()
            case let tab where tab.hasPrefix("picktab="):
                PassagePicker.debugTab = PassagePicker.Tab.allCases.first { $0.rawValue.lowercased() == tab.dropFirst(8) }
            // The page's Bible ("bible=NIV"; "bible=" for NASB95).
            case let b where b.hasPrefix("bible="): model.readerOptions.bible = String(b.dropFirst(6))
            // Verses A to B's Greek or Hebrew under them, as their menu's first item does ("greekunder=5-6").
            case let g where g.hasPrefix("greekunder="):
                let range = g.dropFirst(11).split(separator: "-").compactMap { Int($0) }
                if let a = range.first { model.greekUnderMenu(for: .init(start: a, end: range.last ?? a)).first?.action() }
            // What a click on WORD of verse V would show ("wordinfo=5:flesh"), written to wordinfo.txt in WOL_SNAPSHOT.
            case let w where w.hasPrefix("wordinfo="):
                let parts = w.dropFirst(9).split(separator: ":", maxSplits: 1)
                guard parts.count == 2, let v = Int(parts[0]), let chapter = model.chapter,
                      let dir = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"] else { break }
                let layout = model.layout(chapter, dark: false).layout
                guard let range = layout.verseRanges[v] else { break }
                let at = (layout.text.string as NSString).range(of: String(parts[1]), options: [], range: range)
                let info = at.location == NSNotFound ? nil : layout.word(at: at.location).flatMap(model.wordCard)
                var lines: [String] = []
                if let info {
                    lines.append("\(info.spot.text) · \(info.label) · aligned \(info.aligned)")
                    for item in info.linked {
                        lines.append("\(item.word.original) \(item.word.strong) \(item.word.gloss) \(item.method)")
                        // Lane content-wordcard: the card's roles, "if" and Septuagint lines, and who is speaking.
                        let facts = model.wordFacts(book: model.location.book, chapter: model.location.chapter, word: item.word, nasbPage: info.nasbPage)
                        for line in [facts.rolesLine, facts.ifSentence,
                                     facts.septuagint.map { "Septuagint: \($0.lemma) “\($0.gloss)” \($0.strong)" }].compactMap({ $0 }) {
                            lines.append("  " + line)
                        }
                    }
                    if let speaker = info.speaker { lines.append("speaker: \(speaker)") }
                    if let sentence = info.sentence {
                        let pieces: [String] = sentence.pieces.map { (p: OriginalSentence.Piece) -> String in "\(p.text)[\(p.english.count)]" }
                        lines.append("sentence: " + pieces.joined(separator: " "))
                    }
                } else {
                    lines.append("no card")
                }
                try? lines.joined(separator: "\n").write(to: URL(fileURLWithPath: dir).appending(path: "wordinfo.txt"), atomically: true, encoding: .utf8)
            case let n where n.hasPrefix("select="):
                let range = n.dropFirst(7).split(separator: "-").compactMap { Int($0) }
                if let v = range.first { model.selection = .init(start: v, end: range.last ?? v) }
            // Write by hand on verses A to B ("handwrite=1-4"): the box opens with them on its page.
            case let h where h.hasPrefix("handwrite="):
                let range = h.dropFirst(10).split(separator: "-").compactMap { Int($0) }
                if let a = range.first { model.selection = .init(start: a, end: range.last ?? a); model.handwrite() }
            // Verse V highlighted in COLOR ("highlight=31:gold"), the selection then cleared.
            case let h where h.hasPrefix("highlight="):
                let parts = h.dropFirst(10).split(separator: ":")
                if parts.count == 2, let v = Int(parts[0]) {
                    model.selection = .init(start: v, end: v)
                    model.highlight(String(parts[1]))
                    model.selection = nil
                }
            case "vault":
                if let s = model.selection,
                   let first = model.vault.forPassage(book: model.location.book, chapter: model.location.chapter, start: s.start, end: s.end)
                    .flatMap(\.items).first(where: { $0.kind == "sermon" }) {
                    model.vaultOpening = .init(id: first.id, at: first.at)
                }
            case let q where q.hasPrefix("meaning="):
                do {
                    found = try await model.vault.meaningSearch(String(q.dropFirst(8)), most: 8)
                        .map { String(format: "%.2f %@ — %@%@: %@", $0.score ?? 0, $0.kindName, $0.title, $0.at.map { " at \(VaultText.clock($0))" } ?? "", String($0.excerpt.prefix(90))) }
                } catch {
                    found = ["meaning search failed: \(error.localizedDescription)"]
                }
            case let q where q.hasPrefix("bymeaning="):
                // Notes and verses by meaning (Meaning.swift), into summary.txt.
                do {
                    let hits = try await model.meaningSearch(String(q.dropFirst(10)), verses: true, limit: 5)
                    found = hits.notes.compactMap { h in model.actions.note(h.uid).map { String(format: "%.2f note %@: %@", h.score, $0.anchor.reference, String(model.actions.body($0).prefix(60))) } }
                        + hits.verses.map { String(format: "%.2f verse %@ %d:%d", $0.score, $0.book, $0.chapter, $0.verse) }
                } catch {
                    found = ["meaning search failed: \(error.localizedDescription)"]
                }
            case let g where g.hasPrefix("guide="):
                // The Topic Guide for a theme into summary.txt; `save-study` keeps its key passages.
                guided = await TopicGuide.guide(String(g.dropFirst(6)), model: model)
            case "save-study":
                if let r = guided {
                    let study = try? model.actions.createStudy(title: r.query, query: r.query, introduction: "From the debug scene.",
                                                               items: r.passages.prefix(3).map { TopicStudies.item($0) }
                                                                   + r.topics.prefix(1).map { TopicStudies.item($0) }, library: model.library)
                    if let study { model.libraryOpening = .study(study.uid) }
                    model.changed()
                }
            case let t where t.hasPrefix("tab="): AppModel.viewDefaults.set(String(t.dropFirst(4)), forKey: "nativeStudyTab")
            case let l where l.hasPrefix("bookoverview="): DebugScene.bookOverview(String(l.dropFirst(13)), model: model) // w1-bookpage
            case let l where l.hasPrefix("library="):
                let parts = l.dropFirst(8).split(separator: ":").map(String.init)
                switch parts.first {
                case "topic": model.libraryOpening = Int(parts.last ?? "").map { .topic($0) }
                case "article": model.libraryOpening = Int(parts.last ?? "").map { .article($0) }
                case "creed" where parts.count > 1: model.libraryOpening = .creed(parts[1], item: parts.count > 2 ? Int(parts[2]) : nil)
                case "intro" where parts.count > 2: model.libraryOpening = .introduction(book: parts[1], source: parts[2])
                case "domain" where parts.count > 2: model.libraryOpening = .domain(language: parts[1], code: parts[2])
                case "journey" where parts.count > 1: model.libraryOpening = Int(parts[1]).map { .journey($0) }
                case "books": model.libraryOpening = .books
                // The Topic Guide on a theme, or on its first page (the subjects): library=guide, library=guide:prayer.
                case "guide": model.libraryOpening = .guide(parts.count > 1 ? parts[1] : "")
                // w1-doctrine: a subject's Doctrine page (library=doctrine:justification), or the subjects (library=doctrine).
                case "doctrine": model.libraryOpening = .doctrine(parts.count > 1 ? parts[1] : "")
                // The Library tab searched: library=search:prayer, library=search:Romans 8.
                case "search" where parts.count > 1:
                    model.openLibrary()
                    model.libraryFilter.text = parts.dropFirst().joined(separator: ":")
                // The Library tab on one kind, for its covers (lane library-covers): library=kind:studyBibles.
                case "kind" where parts.count > 1:
                    model.openLibrary()
                    model.libraryFilter.kind = Catalog.Kind(rawValue: parts[1])
                case "maps": model.libraryOpening = .maps
                case "hymns": model.libraryOpening = .hymns
                // The books outside the 66 (library=other); one in a text opens as a book
                // (readbook=other:DRA/TOB@TOB@3).
                case "other": model.libraryOpening = .otherBooks
                case "hymn" where parts.count > 1: model.libraryOpening = model.openLibrary.hymns(matching: parts[1]).first.map { .hymn($0.id) }
                case "picture":
                    // The first of Doré's woodcuts of the place shown (or a map, by number).
                    let id = parts.count > 1 ? Int(parts[1])
                        : model.openLibrary.pictures(book: model.location.book, chapter: model.location.chapter, start: 1, end: 999).first?.id
                    model.libraryOpening = id.map { .picture($0) }
                case "book" where parts.count > 1:
                    model.libraryOpening = .book(parts[1], section: parts.count > 2 ? Int(parts[2]) : nil, at: parts.count > 3 ? Int(parts[3]) : nil)
                case "sermon" where parts.count > 1: model.libraryOpening = Int(parts[1]).map { .sermon($0, at: parts.count > 2 ? Int(parts[2]) : nil) }
                case "study": model.libraryOpening = model.topicStudies().first.map { .study($0.uid) }
                case "addto": model.libraryOpening = model.topicStudies().first.map { .addTo($0.uid) }
                // The Library tab (decision 115), filtered by a kind's name when given
                // (library=tab:books, library=tab:commentaries, library=tab:beside).
                case "tab" where parts.count > 1 && parts[1] == "beside": model.openLibrary(placement: .beside)
                case "tab" where parts.count > 1: model.openLibrary(kind: Catalog.Kind(rawValue: parts[1]))
                // One writer's works in rows by kind (library=author:Timothy Keller; lane reshelving).
                case "author" where parts.count > 1:
                    model.openLibrary()
                    model.libraryFilter.author = parts.dropFirst().joined(separator: ":")
                default: model.openLibrary()
                }
            // The first N sermons of a source, each in its own tab (lane sermon-items): sermontabs=2:Gospel in Life.
            case let t where t.hasPrefix("sermontabs="):
                let parts = t.dropFirst(11).split(separator: ":", maxSplits: 1).map(String.init)
                let count = Int(parts.first ?? "") ?? 2, from = parts.count > 1 ? parts[1] : nil
                for page in model.catalog.filter({ from == nil || $0.from == from }).compactMap(\.sermonPage).prefix(count) {
                    model.openSermonTab(page)
                }
            case let w where w.hasPrefix("word="):
                model.studyingAt = WordAt(book: model.location.book, chapter: model.location.chapter, verse: model.selection?.start ?? 1)
                model.studying = .init(kind: .word, id: String(w.dropFirst(5)), name: "")
            case let b where b.hasPrefix("beside="):
                model.besideColumns = b.dropFirst(7).split(separator: "+").map(String.init)
                model.besideOpen = true
            case let r where r.hasPrefix("reading="): model.readingVerse = Int(r.dropFirst(8))
            case "drafts": model.reviewingDrafts = true
            case let p where p.hasPrefix("parallel="): parallel = String(p.dropFirst(9))
            // The Bible on the page (BibleSwitcher.swift): "bible=ESV", "bible=NASB95"; "under=NASB95" under each verse.
            case let b where b.hasPrefix("bible="): model.readBible(String(b.dropFirst(6)))
            // A Bible in a tab of its own (decision 116): "bibletab=NIV".
            case let b where b.hasPrefix("bibletab="): model.openBibleTab(String(b.dropFirst(9)))
            case let u where u.hasPrefix("under="): model.readerOptions.parallel = String(u.dropFirst(6))
            // The Greek and Hebrew for this run only, never saved (Interlinear.swift): "interlinear=english",
            // "interlinear=english:ribbon" (or :inline) whatever the width; "interlinear-rows=all" or a list of
            // original,translit,lemma,lemmaTranslit,gloss,strong,parsing,expanded; "sympathy=V:P" lights that word.
            case let i where i.hasPrefix("interlinear="):
                let parts = i.dropFirst(12).split(separator: ":").map(String.init)
                InterlinearMode.debugOverride = parts.first.flatMap(InterlinearMode.init(rawValue:))
                InterlinearMode.debugRibbon = parts.count > 1 ? parts[1] == "ribbon" : nil
            case let r where r.hasPrefix("interlinear-rows="):
                let names = Set(r.dropFirst(17).split(separator: ",").map(String.init))
                let all = names.contains("all")
                InterlinearMode.debugRows = ReverseRows(
                    original: all || names.contains("original"), translit: all || names.contains("translit"), lemma: all || names.contains("lemma"),
                    lemmaTranslit: all || names.contains("lemmaTranslit"), gloss: all || names.contains("gloss"),
                    strong: all || names.contains("strong"), parsing: all || names.contains("parsing"), expanded: names.contains("expanded"))
            case let s where s.hasPrefix("sympathy="):
                let parts = s.dropFirst(9).split(separator: ":").compactMap { Int($0) }
                if parts.count == 2 {
                    SympatheticFocus.shared.set(.init(place: "\(model.location.book) \(model.location.chapter)",
                                                      keys: [WordKey(verse: parts[0], position: parts[1])]), from: nil)
                }
            case let q where q.hasPrefix("sermons-meaning="):
                do {
                    let cards = try await model.sermonsByMeaning(String(q.dropFirst(16)), most: 5)
                    found.append("sermons: " + cards.map { "\($0.label) \($0.title) @\($0.at ?? -1)" }.joined(separator: " | "))
                } catch { found.append("sermons: \(error.localizedDescription)") }
            case "vault-import": model.importingVault = true
            case "bring-in":
                // Every document that can come in, each on its own passage.
                let have = model.vaultBroughtIn()
                _ = model.bringInVault(model.vault.importItems().filter { have[$0.path] == nil && $0.passage != nil }.map { ($0, nil) })
            case "accept-draft", "edit-draft", "dismiss-draft":
                guard let draft = model.drafts().first(where: { $0.status == "pending" }) else { break }
                let current = draft.noteUID.flatMap { model.actions.note($0) }.flatMap { model.actions.current($0) }
                if step == "accept-draft" { model.acceptDraft(draft, reviewed: current?.uid) }
                if step == "edit-draft" { model.editDraft(draft) }
                if step == "dismiss-draft" { model.dismissDraft(draft) }
            case "bookmark": model.toggleBookmark()
            case "today": model.showingToday = true
            case "mcheyne", "mcheyne-january":
                // M'Cheyne's calendar from the reference data, as the Today page's menu starts it.
                let calendar = model.openLibrary.calendar("mcheyne")
                model.save {
                    try model.actions.startPlan(kind: "mcheyne", books: model.books,
                                                calendar: Daily.calendarDays(calendar, start: model.today, fromJanuary: step == "mcheyne-january"),
                                                named: "M‘Cheyne’s calendar", today: model.today)
                }
            case "fiveday":
                // The Five Day schedule and Horner's ten lists, as Start a plan starts them (lane content-plans).
                model.save {
                    try model.actions.startPlan(kind: Daily.fiveDay, books: model.books,
                                                calendar: Daily.fiveDayDays(model.openLibrary.calendar(Daily.fiveDay), start: model.today),
                                                named: Daily.fiveDayName, today: model.today)
                }
            case "horner":
                model.save {
                    try model.actions.startPlan(kind: Daily.horner, books: model.books, calendar: Daily.hornerDays(books: model.books),
                                                named: Daily.hornerName, today: model.today)
                }
            case "read": model.toggleRead()
            case "memorize": model.memorizeSelection()
            case "trash": if let uid = model.editing?.noteUID { model.trash(uid) }
            case let s where s.hasPrefix("readbook=") || s.hasPrefix("bookbeside="):
                let value = String(s.drop { $0 != "=" }.dropFirst())
                let (spec, para) = value.contains("#") ? (String(value.split(separator: "#")[0]), Int(value.split(separator: "#")[1])) : (value, nil)
                let parts = spec.components(separatedBy: "@")
                guard let id = Reading.BookID(resource: parts[0]) else { break }
                let page = parts.count == 3 ? Int(parts[2]).map { Reading.PageID(book: id, key: parts[1], number: $0) } : nil
                model.openBook(id, page: page, paragraph: para, placement: s.hasPrefix("readbook=") ? .reader : .beside)
            // The window's tiles (decision 118): a starting point, an arrangement, a tab moved to a
            // new tile at an edge of the tile holding it (or of the active one), or onto tile N's strip.
            case "sidebar":  // the first strip's sidebar button
                model.sidebarToggles += 1
            case let s where s.hasPrefix("start="):
                if let point = StartingPoint(rawValue: String(s.dropFirst(6))) { model.start(point) }
            case let s where s.hasPrefix("arrange="):
                if let a = Tiles.Arrangement(rawValue: String(s.dropFirst(8))) { model.arrange(a) }
            case let s where s.hasPrefix("tilesplit="):
                let parts = s.dropFirst(10).split(separator: ":").map(String.init)
                if parts.count == 2, let edge = Tiles.Edge(rawValue: parts[1]) {
                    let beside = model.tiles.tile(holding: parts[0])?.id ?? model.tiles.active
                    model.splitTab(parts[0], beside: beside, edge: edge)
                }
            case let s where s.hasPrefix("opentab="):
                // A tab by id into tile N (or the active one): a strip of many tabs (lane Tidy strips).
                // Ids hold colons ("page:search"): the tile's number is what follows the last one.
                var id = String(s.dropFirst(8)), n: Int?
                if let colon = id.lastIndex(of: ":"), let k = Int(id[id.index(after: colon)...]) {
                    n = k
                    id = String(id[..<colon])
                }
                let tile = n.flatMap { model.tiles.tiles.indices.contains($0 - 1) ? model.tiles.tiles[$0 - 1].id : nil }
                model.tiles.open(id, in: tile ?? model.tiles.active)
            case let s where s.hasPrefix("tilemove="):
                let parts = s.dropFirst(9).split(separator: ":").map(String.init)
                if parts.count == 2, let n = Int(parts[1]), model.tiles.tiles.indices.contains(n - 1) {
                    model.moveTab(parts[0], to: model.tiles.tiles[n - 1].id)
                }
            case let s where s.hasPrefix("timeopen=") || s == "timelibrary":
                // How long opening a work freezes the app, as a click in the Library opens it (a
                // catalog id or title, else a reader resource), or opening the Library itself
                // (`timelibrary`, its catalog built the first time): the call itself, then the
                // longest gap between main-thread turns over the next two seconds (the redraw, the
                // text laid out), appended to timing.txt in WOL_SNAPSHOT's folder.
                let key = s == "timelibrary" ? "the Library" : String(s.dropFirst(9))
                let started = ContinuousClock.now
                if s == "timelibrary" { model.openLibrary() }
                else if let work = model.catalog.first(where: { $0.id == key || $0.title == key }) { model.open(work) }
                else if let id = Reading.BookID(resource: key) { model.openBook(id) }
                let call = ContinuousClock.now - started
                var longest = Duration.zero, last = ContinuousClock.now
                let end = last + .seconds(2)
                while ContinuousClock.now < end {
                    try? await Task.sleep(for: .milliseconds(1))
                    let now = ContinuousClock.now
                    longest = max(longest, now - last)
                    last = now
                }
                func ms(_ d: Duration) -> String { "\(Int(d / .milliseconds(1))) ms" }
                let line = "open \(key): the call \(ms(call)), then the longest freeze \(ms(longest))\n"
                if let dir = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"] {
                    let file = URL(filePath: dir).appending(path: "timing.txt")
                    let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
                    try? (old + line).write(to: file, atomically: true, encoding: .utf8)
                }
            case let s where s.hasPrefix("biblebeside="):
                model.bibleBeside = s.hasSuffix("1")
            case let s where s.hasPrefix("booksel="):
                guard let session = model.currentBook ?? model.besideBooks.values.first else { break }
                let parts = s.dropFirst(8).split(separator: ":")
                guard let n = Int(parts[0]) else { break }
                if parts.count > 1 {
                    let range = parts[1].split(separator: "-").compactMap { Int($0) }
                    session.selection = .init(start: n, end: n, startOffset: range.first, endOffset: range.last)
                } else {
                    session.selection = .init(start: n, end: n)
                }
                session.revealToken += 1
                model.surface = session
            case "booknote":
                if let anchor = model.selectedAnchor() {
                    model.editing = nil
                    model.newNote(on: anchor)
                    model.editorText = "Calvin's point here: Scripture's authority is sealed by the Spirit. See Romans 8:16."
                    model.save()
                }
            case let s where s.hasPrefix("bookmark="):
                model.highlight(String(s.dropFirst(9)))
            case let s where s.hasPrefix("bookscroll="):
                if let session = model.currentBook ?? model.besideBooks.values.first, let n = Int(s.dropFirst(11)) {
                    session.go(to: session.pageID, paragraph: n)
                    model.followLock = nil
                    model.bookRead(session, paragraph: n)
                }
            case let s where s.hasPrefix("bookref="):
                if let session = model.currentBook ?? model.besideBooks.values.first, let n = Int(s.dropFirst(8)),
                   let ref = session.page?.paragraphs.flatMap(\.refs).dropFirst(max(0, n - 1)).first {
                    model.openReference(ref.passage, from: session)
                }
            case let s where s.hasPrefix("booklink="):
                (model.currentBook ?? model.besideBooks.values.first)?.linked = s.hasSuffix("1")
            case let s where s.hasPrefix("bookpage="):
                if let session = model.currentBook ?? model.besideBooks.values.first, let page = session.page,
                   let to = s.hasSuffix("next") ? page.next : page.previous {
                    session.go(to: to)
                }
            case let s where s.hasPrefix("biblescroll="):
                // The Bible scrolled to a verse, as by hand (linked books follow it).
                if let n = Int(s.dropFirst(12)) {
                    model.followLock = nil
                    model.bibleScrollVerse = n
                    model.bibleScrollToken += 1
                }
            case let s where s.hasPrefix("booksearch="):
                // The book's own search, its first result opened, into summary.txt.
                if let session = model.currentBook ?? model.besideBooks.values.first {
                    let words = String(s.dropFirst(11))
                    let found = model.shelf.search(session.book, words)
                    DebugScene.found = found.prefix(5).map { "search \(words): \($0.title) — \($0.snippet.prefix(80))" }
                    if let first = found.first { session.find(words, on: first); model.surface = session }
                }
            case let s where s.hasPrefix("bookpaged="):
                // The Paged view (this device's choice; a simulator's or a scratch run's own).
                // A scratch run's choice is its own (AppModel.viewDefaults, the windows' @AppStorage).
                AppModel.viewDefaults.set(s.hasSuffix("1"), forKey: "bookPaged")
            case let s where s.hasPrefix("bookturn="):
                // Turn pages on (positive) or back, a moment apart.
                if let session = model.currentBook ?? model.besideBooks.values.first, let n = Int(s.dropFirst(9)) {
                    for _ in 0..<abs(n) {
                        session.turn(n > 0 ? 1 : -1)
                        try? await Task.sleep(for: .milliseconds(700))
                    }
                }
            case let s where s.hasPrefix("booktext="):
                if let size = Double(s.dropFirst(9)) { model.bookFontSize = size }
            // Sermons he heard, on a scratch store (SermonModel.swift's debugSermonStep lists them).
            case let s where s.hasPrefix("sermon-") || s.hasPrefix("sermon="): model.debugSermonStep(s)
            // Writing a sermon down (lane C2, App/SermonCaptureModel.swift): c2-sermon, c2-go=REF, c2-main=REF.
            case let s where s.hasPrefix("c2-"): model.debugCaptureStep(s)
            // Lane H: templates, outlines, the resume card (DebugSermonExtras.swift).
            case let s where s.hasPrefix("h-"): await hStep(s, model)
            case "styles":
                // One style per verse, 4 onwards, to see them drawn.
                let styles = ["underline", "double-underline", "wavy", "dotted", "bold", "italic", "large", "strike", "glow",
                              "fire", "small-caps", "solid", "text", "box", "study-believe", "shadow"]
                let colors = ["blue", "green", "red", "purple", "gold", "rose", "orange", "brown", "blue", "red", "purple", "green", "blue", "gold", "blue", "gray"]
                for (i, style) in styles.enumerated() {
                    model.selection = .init(start: 4 + i, end: 4 + i)
                    model.highlight(colors[i], style: style)
                }
                model.selection = nil
            // Moving between devices (lane E): another device's work and places, sync events.
            default: await awayStep(step, model)
            }
    }

    #if os(iOS)
    /// `WOL_WINDOW=<width>x<height>`: the app laid out as in a window of that size (a Split View
    /// share, a window beside GoodNotes, the iPad turned), shrunk to fit the screen when it's
    /// bigger, so every size can be checked by screenshot in one simulator. The simulator turns
    /// and resizes only by hand, so this stands in: the size class is the one iPadOS gives such a
    /// window, and only screenshots are meant (touches land unscaled).
    /// Several sizes, comma-separated, are taken in turn every `WOL_WINDOW_STEP` seconds (default
    /// 4), as a window being resized or the iPad turning.
    struct Window: ViewModifier {
        static let sizes: [CGSize] = (ProcessInfo.processInfo.environment["WOL_WINDOW"] ?? "").split(separator: ",").compactMap { item in
            let parts = item.split(separator: "x").compactMap { Double($0) }
            return parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : nil
        }
        @State private var index = 0

        func body(content: Content) -> some View {
            if !Self.sizes.isEmpty {
                let size = Self.sizes[index % Self.sizes.count]
                GeometryReader { geo in
                    let scale = min(1, geo.size.width / size.width, geo.size.height / size.height)
                    content
                        .environment(\.horizontalSizeClass, size.width < 640 ? .compact : .regular)
                        .frame(width: size.width, height: size.height)
                        .background(Color(uiColor: .systemBackground))
                        .clipped()
                        .scaleEffect(scale, anchor: .topLeading)
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                }
                .background(Color.black)
                .task {
                    let step = Double(ProcessInfo.processInfo.environment["WOL_WINDOW_STEP"] ?? "") ?? 4
                    for _ in 1..<Self.sizes.count {
                        try? await Task.sleep(for: .seconds(step))
                        index += 1
                    }
                }
            } else {
                content
            }
        }
    }
    #endif

    #if os(macOS)
    /// The app's window as it draws, into window.png (and window-dark.png), off-screen.
    static func renderWindow(_ model: AppModel, size: CGSize, into dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for dark in [false, true] {
            // `WOL_MAC_TOOLBAR=1`: a titled window as the app's (WordsOfLifeApp: .hiddenTitleBar,
            // decision 118): its traffic lights over the first strip, no title row, drawn with them.
            let toolbar = ProcessInfo.processInfo.environment["WOL_MAC_TOOLBAR"] == "1"
            let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10000, y: -10000), size: size),
                                  styleMask: toolbar ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.borderless],
                                  backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let host = NSHostingView(rootView: RootView().modifier(PassageLinkRoot()).environment(model)
                .defaultAppStorage(AppModel.viewDefaults).tint(Theme.accent)
                .background(Theme.deskStyle))
            if toolbar {
                host.sceneBridgingOptions = [.toolbars, .title]
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
            }
            host.frame = CGRect(origin: .zero, size: size)
            window.contentView = host
            // The toolbar's window takes the content's ideal size unless told (it came out 1944 tall).
            if toolbar { window.setContentSize(size) }
            window.layoutIfNeeded()
            try? await Task.sleep(for: .seconds(2.5))
            // `WOL_MAC_THEN=step,step`: steps taken once the window is laid out (what a change does
            // to a window already showing, as the split columns had their widths before it).
            if !dark, let then = ProcessInfo.processInfo.environment["WOL_MAC_THEN"] {
                for step in then.split(separator: ",").map(String.init) { await perform(step, model) }
                try? await Task.sleep(for: .seconds(1.5))
            }
            // `WOL_PASSAGE_HOVER=1`: references' previews opened as hovering opens them (DebugScene+PassageLinks.swift).
            if !dark { await passageHoverInWindow(host, into: dir) }
            if toolbar, host.frame.size != size {
                window.setContentSize(size)
                try? await Task.sleep(for: .seconds(0.5))
            }
            host.layoutSubtreeIfNeeded()
            var metrics: [String] = []
            func inspect(_ view: NSView) {
                if let text = view as? ChapterTextView.QuotingTextView {
                    metrics.append("frame \(text.frame), gutter \(text.gutter), container \(text.textContainer?.containerSize ?? .zero), margin \(text.marginLayer.frame)")
                }
                // The page's scroll bars: the style AppKit gave them and where they lie (lane scroll-bars).
                if let scroll = view as? ChapterTextView.ChapterScrollView {
                    func bar(_ scroller: NSScroller?) -> String {
                        guard let scroller else { return "none" }
                        return "\(scroller.frame)" + (scroller.isHidden ? " hidden" : "")
                    }
                    metrics.append("scroll \(scroll.frame.size), bars \(scroll.scrollerStyle == .legacy ? "always drawn" : "while scrolling"), "
                                   + "end room \(scroll.contentInsets.bottom), sideways bar \(bar(scroll.horizontalScroller)), down bar \(bar(scroll.verticalScroller))")
                }
                for child in view.subviews { inspect(child) }
            }
            inspect(host)
            try? metrics.joined(separator: "\n").write(to: dir.appending(path: dark ? "reader-metrics-dark.txt" : "reader-metrics.txt"), atomically: true, encoding: .utf8)
            let drawn: NSView = toolbar ? (host.superview ?? host) : host
            if let rep = drawn.bitmapImageRepForCachingDisplay(in: drawn.bounds) {
                drawn.cacheDisplay(in: drawn.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: dark ? "window-dark.png" : "window.png"))
            }
            window.contentView = nil
        }
        // Reader options is a popover, which the window doesn't draw either: `WOL_READER_OPTIONS=1`
        // draws its panel alone (options.png, options-dark.png), its AppKit controls included.
        if ProcessInfo.processInfo.environment["WOL_READER_OPTIONS"] == "1" {
            for dark in [false, true] {
                let window = NSWindow(contentRect: CGRect(x: -10000, y: -10000, width: 360, height: 640), styleMask: [.borderless],
                                      backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let host = NSHostingView(rootView: ReaderOptionsPanel().environment(model).background(Color(nsColor: .windowBackgroundColor)))
                host.frame = CGRect(x: 0, y: 0, width: 360, height: 640)
                window.contentView = host
                window.layoutIfNeeded()
                try? await Task.sleep(for: .seconds(1.5))
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: dark ? "options-dark.png" : "options.png"))
                }
                window.contentView = nil
            }
        }
        // The drawing box is a sheet on the Mac, which the window above doesn't draw: it goes into
        // a window of its own too (drawing-window.png), its canvas included, after its own
        // WOL_DRAWING_OPEN steps have run there; 980 by 720 (the sheet's usual size), or
        // `WOL_DRAWING_WINDOW=<w>x<h>`. A leaf's page in its tab is in the window's picture already, and a
        // second box here would be a second canvas on that leaf (lane leaf-tabs).
        if let request = model.drawing, request.leafTab == nil {
            let parts = (ProcessInfo.processInfo.environment["WOL_DRAWING_WINDOW"] ?? "").split(separator: "x").compactMap { Double($0) }
            let box = parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : CGSize(width: 980, height: 720)
            for dark in [false, true] {
                let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10000, y: -10000), size: box), styleMask: [.borderless],
                                      backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                // The windows' own store (a debug copy's), as the app's windows have it: the box's
                // @AppStorage (Page only) must never reach the installed app's preferences.
                let host = NSHostingView(rootView: DrawingSheet(request: request).environment(model).defaultAppStorage(AppModel.viewDefaults)
                    .background(Color(nsColor: .windowBackgroundColor)))
                host.frame = CGRect(origin: .zero, size: box)
                window.contentView = host
                window.layoutIfNeeded()
                try? await Task.sleep(for: .seconds(5))
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: dark ? "drawing-window-dark.png" : "drawing-window.png"))
                }
                window.contentView = nil
            }
        }
    }
    #endif

    /// Renders the SwiftUI screens off-screen to PNGs (works while the Mac's screen is locked).
    /// Platform text and canvas views inside them draw as blank space.
    static func snapshot(_ model: AppModel, into dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func save<V: View>(_ name: String, _ view: V, width: CGFloat, height: CGFloat) {
            for dark in [false, true] {
                // From the top: a long page runs off the bottom rather than both ends.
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
        var summary: [String] = ["chapter notes: \(model.notesInChapter().count)",
                                 "at: \(model.location.book) \(model.location.chapter) selection \(String(describing: model.selection)) "
                                 + "problem \(model.problem ?? "-") searching \(model.searching) \(model.searchQuery)",
                                 "back: " + model.backStack.map { "\($0.label) \($0.spot.map { "@\($0.verse)+\($0.offset)" } ?? "@top")" }.joined(separator: " | ")
                                 + "; spot asked \(model.bibleSpot.map { "\($0.verse)+\($0.offset)" } ?? "-")",
                                 "titles: " + model.allNotes().map(\.title).filter { !$0.isEmpty }.joined(separator: " | "),
                                 "walkthrough: " + (model.walkthrough.map { "\($0.step) on \($0.verseName)" } ?? "-")]
        for (label, filter) in [("all", NoteFilter()), ("gospels", NoteFilter(book: "group:Gospels")), ("nt", NoteFilter(book: "nt")),
                                ("ot", NoteFilter(book: "ot")), ("grace", NoteFilter(query: "verdict")), ("handwritten", NoteFilter(query: "handwritten")),
                                ("this week", NoteFilter(dates: .week))] {
            model.filter = filter
            summary.append("\(label): \(model.allNotes().map(\.anchor.reference).joined(separator: ", "))")
        }
        model.filter = NoteFilter()
        // Books (BookSession.swift): what's open, where, and what's on the page.
        summary.append("tabs: " + model.openBooks.map { $0.book.resource + ($0.book == model.tab ? "*" : "") }.joined(separator: ", ")
                       + "; beside: " + model.besideColumns.joined(separator: ", ") + "; bible beside \(model.bibleBeside)")
        for session in model.openBooks + Array(model.besideBooks.values) {
            guard let page = session.page else { summary.append("book \(session.book.resource): no page"); continue }
            summary.append("book \(session.book.resource) linked \(session.linked) follows \(model.shelf.follows(session.book)): page \(page.id.key)#\(page.id.number) "
                           + "“\(page.title)” \(page.paragraphs.count) paragraphs, \(page.paragraphs.reduce(0) { $0 + $1.refs.count }) references, top \(session.topParagraph), "
                           + "previous \(page.previous.map { "\($0.number)" } ?? "-") next \(page.next.map { "\($0.number)" } ?? "-")")
            summary.append("  selected: " + (session.selectedAnchor().map { "\($0.reference) “\($0.quote.prefix(60))”" } ?? "-")
                           + "; paged \(UserDefaults.standard.bool(forKey: "bookPaged")) page \(session.pageShown) of \(session.pageCount)")
            summary.append("  notes on page: " + model.notes(onPage: page).map { "\($0.anchor.reference) “\($0.anchor.quote.prefix(40))”" }.joined(separator: " | "))
            summary.append("  highlights on page: " + model.marks(onPage: page).map { "\($0.mark.color) \($0.anchor.reference)" }.joined(separator: " | "))
            summary.append("  first paragraphs: " + page.paragraphs.prefix(3).map { "[\($0.kind)] \($0.text.prefix(70))" }.joined(separator: " / "))
            summary.append("  references: " + page.paragraphs.flatMap(\.refs).prefix(6).map { "\($0.passage.formatted)" }.joined(separator: ", "))
        }
        summary.append("reading places: " + model.readingPlaces().map { "\($0.uid) @ \($0.title) ¶\($0.paragraph)" }.joined(separator: " | "))
        // The book's page as its text view lays it out (text views draw blank in ImageRenderer).
        for (i, session) in (model.openBooks + Array(model.besideBooks.values)).enumerated() {
            for dark in [false, true] {
                guard let laid = model.layout(session, dark: dark)?.layout else { continue }
                let width: CGFloat = 640, height: CGFloat = 1400
                let text = laid.text
                #if os(macOS)
                let image = NSImage(size: CGSize(width: width + 48, height: height), flipped: true) { rect in
                    (dark ? NSColor.black : NSColor.white).setFill()
                    rect.fill()
                    text.draw(with: CGRect(x: 24, y: 20, width: width, height: height - 40), options: [.usesLineFragmentOrigin], context: nil)
                    return true
                }
                if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try? png.write(to: dir.appending(path: "book-\(i)\(dark ? "-dark" : "").png"))
                }
                #else
                let image = UIGraphicsImageRenderer(size: CGSize(width: width + 48, height: height)).image { _ in
                    (dark ? UIColor.black : UIColor.white).setFill()
                    UIRectFill(CGRect(x: 0, y: 0, width: width + 48, height: height))
                    text.draw(with: CGRect(x: 24, y: 20, width: width, height: height - 40), options: [.usesLineFragmentOrigin], context: nil)
                }
                try? image.pngData()?.write(to: dir.appending(path: "book-\(i)\(dark ? "-dark" : "").png"))
                #endif
            }
        }
        let queue = model.actions.reviewQueue(today: model.today)
        summary.append("today: \(queue.cards.count) cards, \(queue.waiting) waiting; memory due \(model.memoryDue.count); plans "
                       + model.actions.fetch(ReadingPlan.self).map(\.name).joined(separator: ", ") + "; read today \(model.isReadToday); links here "
                       + model.actions.links(book: model.location.book, chapter: model.location.chapter).map { "\($0.here.label)→\($0.there.label)" }.joined(separator: ", "))
        let reads = model.actions.readDays(), chapters = Dictionary(model.books.map { ($0.name, $0.chapters) }, uniquingKeysWith: { a, _ in a })
        for plan in model.actions.fetch(ReadingPlan.self) {
            let s = Daily.status(plan, today: model.today, reads: reads, chapters: chapters, schedule: model.actions.schedule(of: plan))
            summary.append("plan \(plan.name) (\(plan.kind), \(plan.trackBooks.count) tracks or days): today " + s.portion.map { $0.label + ($0.read ? " ✓" : "") }.joined(separator: ", ")
                           + "; \(s.done)/\(s.total), \(s.daysLeft) days left, ahead \(s.ahead), earlier to read \(s.catchUp.count)")
        }
        summary.append("bookmarks: \(model.bookmarks().map { "\($0.book) \($0.chapter):\($0.start.map(String.init) ?? "-") \($0.label)" }.joined(separator: ", ")); trash: \(model.trashed().count); recent: \(model.recent.map { "\($0.book) \($0.chapter)" }.joined(separator: ", "))")
        let backups = (try? FileManager.default.contentsOfDirectory(atPath: Backups.folder.path)) ?? []
        summary.append("backups: \(backups.sorted().joined(separator: ", "))")
        if let e = model.editing {
            summary.append("editor body: \(e.body.replacingOccurrences(of: "\n", with: " / "))")
            for id in DrawingFormat.references(in: e.body) {
                if let d = model.actions.drawing(id) {
                    summary.append("drawing \(id.prefix(8)): \(d.strokes.count) strokes, paper \(d.paper), height \(d.height), "
                                   + d.strokes.map { "\($0.tool)/\($0.color)/\($0.size)/\($0.points.count)pts p\(String(format: "%.2f", $0.points.map { $0[2] }.min() ?? 0))–\(String(format: "%.2f", $0.points.map { $0[2] }.max() ?? 0))" }.joined(separator: "; "))
                    for t in d.texts {
                        summary.append("drawing text at \(t.x),\(t.y) width \(t.width) size \(t.size) \(t.color): \(t.text.replacingOccurrences(of: "\n", with: " / "))")
                    }
                }
            }
            if let uid = e.noteUID {
                summary.append("note names: " + (model.noteMentions()[uid] ?? []).map(\.label).joined(separator: ", "))
            }
        }
        if let s = model.selection, model.openLibrary.isAvailable {
            let book = model.location.book, chapter = model.location.chapter
            summary.append("library on \(book) \(chapter):\(s.start): " + model.openLibrary.commentaries(book: book, chapter: chapter, start: s.start, end: s.end)
                .map { "\($0.source.short) \($0.comments.map(\.label).joined(separator: "/"))\($0.overview == nil ? "" : " +overview")" }.joined(separator: "; "))
            summary.append("translations: " + model.openLibrary.translations(book: book, chapter: chapter, start: s.start, end: s.end)
                .map { "\($0.source.short): \($0.verses.first?.text.prefix(40) ?? "")" }.joined(separator: " | "))
            let lib = model.openLibrary, words = model.selectionWords(book, chapter, s.start, s.end)
            summary.append("library kinds: \(lib.kinds.sorted().joined(separator: ", ")); counts \(String(describing: lib.counts(book: book, chapter: chapter, start: s.start, end: s.end)))")
            if let f = lib.fathers(book: book, chapter: chapter, start: s.start, end: s.end) {
                summary.append("fathers \(f.total): " + f.entries.prefix(4).map { "\($0.father)\($0.year.map { " (\($0))" } ?? "") on \($0.on)" }.joined(separator: " | "))
            }
            summary.append("topics: " + lib.topics(book: book, chapter: chapter, start: s.start, end: s.end, words: words).prefix(8)
                .map { "\($0.name) (\($0.index))" }.joined(separator: ", "))
            summary.append("dictionary: " + lib.articles(book: book, chapter: chapter, start: s.start, end: s.end, words: words).prefix(8)
                .map { "\($0.title) (\(OpenLibrary.dictionaryName($0.source)))" }.joined(separator: ", "))
            summary.append("confessions: " + lib.confessions(book: book, chapter: chapter, start: s.start, end: s.end).prefix(5)
                .map { "\($0.document) \($0.label)" }.joined(separator: " | "))
            var sets: [String] = []
            for set in lib.parallels(book: book, chapter: chapter, start: s.start, end: s.end) {
                let refs = set.refs.map { r in
                    let p = model.passage(r, most: 4)
                    return r.label + (lib.septuagint(book: r.book, chapter: p.chapter, start: p.start, end: p.end).map { " [LXX \($0.label)]" } ?? "")
                }
                sets.append("\(set.here) ∥ " + refs.joined(separator: ", "))
            }
            summary.append("parallels: " + sets.joined(separator: " | "))
        }
        if let day = model.openLibrary.devotional(day: String(model.today.suffix(5))) {
            summary.append("devotional \(model.today.suffix(5)): " + day.readings.map { "\($0.source) \($0.time) “\($0.title)” \($0.ref?.label ?? "-")" }.joined(separator: " | ")
                           + "; daily light " + day.dailyLight.map { "\($0.time) \($0.refs.map(\.label).joined(separator: ", "))" }.joined(separator: " | "))
        }
        if model.besideOpen {
            let book = model.location.book, chapter = model.location.chapter
            for id in model.besideColumns {
                let c = model.columnCommentary(id, book: book, chapter: chapter)
                let current = model.readingVerse.flatMap { OpenLibrary.entry(for: $0, in: c?.entries ?? []) }
                summary.append("beside \(id): \(c?.entries.count ?? 0) entries, following verse \(model.readingVerse.map(String.init) ?? "-") → "
                               + (current.map { "\(OpenLibrary.span(c!.entries[$0], lastVerse: model.chapter?.verses.last?.number ?? 999)): \(c!.entries[$0].text.prefix(60))" } ?? "the top"))
            }
        }
        if let page = model.libraryOpening { summary.append("library page: \(page.id)") }
        if let g = guided {
            summary.append("guide “\(g.query)”: meaning \(g.meaning) \(g.reason ?? ""); verses indexed \(g.versesIndexed), library \(g.libraryIndexed)")
            summary.append("guide notes: " + g.notes.map { "\($0.why) \(model.actions.note($0.uid)?.anchor.reference ?? "?")" }.joined(separator: ", "))
            summary.append("guide passages: " + g.passages.prefix(8).map { "\($0.passage.label) [\($0.reasons.map(\.label).joined(separator: "; "))\($0.closeness.map { String(format: " %.2f", $0) } ?? "")]" }.joined(separator: " | "))
            summary.append("guide topics: " + g.topics.map { "\($0.row.name) (\($0.row.index), \($0.why))" }.joined(separator: ", "))
            summary.append("guide articles: " + g.articles.prefix(6).map { "\($0.row.title) (\($0.row.source), \($0.why))" }.joined(separator: ", "))
            summary.append("guide confessions: " + g.confessions.map { "\($0.item.document) \($0.item.label)" }.joined(separator: ", "))
            summary.append("guide fathers: " + g.fathers.map { "\($0.entry.father) on \($0.passage)" }.joined(separator: ", "))
            summary.append("guide vault: " + ((g.hub.map { ["hub " + $0.title] } ?? []) + g.documents.prefix(6).map(\.title)).joined(separator: " | "))
        }
        summary.append("topic studies: " + model.topicStudies().map { "\($0.title) (\(TopicStudies.items($0).count) items)" }.joined(separator: ", "))
        if let s = model.selection, let found = model.sermons.forPassage(book: model.location.book, chapter: model.location.chapter, start: s.start, end: s.end) {
            summary.append("sermons on \(model.location.book) \(model.location.chapter):\(s.start): \(found.texts.count) preached ("
                           + found.texts.prefix(3).map { "\($0.label) \($0.title)" }.joined(separator: "; ") + "), \(found.expositions.count) expositions, "
                           + "\(found.quotingTotal) citing; commentaries " + model.commentaries(model.location.book, model.location.chapter, s.start, s.end)
                .map { "\($0.source.short) \($0.comments.count)" }.joined(separator: ", "))
        }
        if case .sermon(let id, _)? = model.libraryOpening, let sermon = model.sermons.sermon(id) {
            summary.append("sermon: \(sermon.card.label) \(sermon.card.title), \(sermon.blocks.count) paragraphs, texts "
                           + sermon.texts.map(\.label).joined(separator: ", ") + ", first words: " + String(sermon.blocks.first?.plain.prefix(80) ?? ""))
        }
        let importing = model.vault.importItems(), brought = model.vaultBroughtIn()
        summary.append("vault import: \(importing.count) documents, \(brought.count) in the study, \(model.vaultWaiting) to bring in; "
                       + importing.prefix(4).map { item in "\(item.card.title.prefix(30)) → \(item.passages.first { $0.key == item.passage }?.label ?? "-") (\(item.notebook))" }.joined(separator: " | "))
        summary.append("drafts: " + model.drafts().map { "\($0.status) \($0.kind) \(DraftCard.place($0, model: model))\($0.edited ? " (edited)" : "")" }
            .joined(separator: " | ") + "; sheet open \(model.reviewingDrafts)")
        if model.vault.isAvailable {
            let st = model.vault.status()
            summary.append("vault: \(st.documents) documents, \(st.references) references, \(st.indexed) of \(st.passages) passages indexed")
            if let s = model.selection {
                for g in model.vault.forPassage(book: model.location.book, chapter: model.location.chapter, start: s.start, end: s.end) {
                    summary.append("vault on \(model.location.book) \(model.location.chapter):\(s.start) \(g.name) \(g.total): "
                                   + g.items.prefix(4).map { $0.title + ($0.at.map { " @\(VaultText.clock($0))" } ?? "") }.joined(separator: " | "))
                }
            }
            summary += found.map { "meaning: " + $0 }
        }
        // The reader extras of 0.43: another translation under each verse, the BSB's English order
        // and renderings, the Bible map by notes and highlights, a study printed, sermons by meaning.
        if let chapter = model.chapter {
            if !parallel.isEmpty {
                var extras = model.chapterExtras(chapter)
                extras.beside = model.openLibrary.chapterText(book: chapter.book, chapter: chapter.chapter, source: parallel)
                let layout = ChapterLayout(chapter: chapter, marks: model.marksInChapter(), notes: model.notesInChapter(), fontSize: 18, dark: false, extras: extras)
                summary.append("beside \(parallel): \(extras.beside?.verses.count ?? 0) verses, labels \(extras.beside?.labels.sorted { $0.key < $1.key }.prefix(3).map { "\($0.key)→\($0.value)" } ?? [])")
                summary.append("reader with \(parallel): " + layout.text.string.prefix(400).replacingOccurrences(of: "\n", with: " ¶ "))
                #if os(macOS)
                let size = CGSize(width: 640, height: 900)
                let image = NSImage(size: size, flipped: true) { _ in
                    NSColor.white.setFill()
                    NSRect(origin: .zero, size: size).fill()
                    layout.text.draw(with: NSRect(x: 20, y: 20, width: size.width - 40, height: size.height - 40), options: [.usesLineFragmentOrigin])
                    return true
                }
                if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try? png.write(to: dir.appending(path: "reader-beside.png"))
                }
                #endif
            }
            if let s = model.selection {
                for v in model.openLibrary.bsbInterlinear(book: chapter.book, chapter: chapter.chapter, start: s.start, end: min(s.end, s.start + 1)) {
                    summary.append("bsb order \(v.verse): " + v.words.map { w in "\(w.english.isEmpty ? (w.withNext ? "↘" : "—") : w.english)=\(w.original)" }.joined(separator: " "))
                }
            }
            let counts = model.actions.chapterCounts()
            summary.append("map by study: \(counts.count) chapters with notes or highlights; here \(counts["\(chapter.book)|\(chapter.chapter)"].map { "\($0.notes) notes, \($0.highlights) highlights" } ?? "none"); "
                           + "level \(Daily.mapLevel(counts["\(chapter.book)|\(chapter.chapter)"].map { $0.notes + $0.highlights } ?? 0))")
        }
        if case .word? = model.studying?.kind, let id = model.studying?.id, let bsb = model.openLibrary.bsbRenderings(id) {
            summary.append("bsb renders \(id) (\(bsb.total)): " + bsb.renderings.prefix(8).map { "“\($0.english)” \($0.count)" }.joined(separator: ", "))
        }
        if case .word? = model.studying?.kind, let id = model.studying?.id {
            summary.append("vine on \(id): " + model.openLibrary.articles(strong: id).map(\.title).joined(separator: ", "))
        }
        if let s = model.selection, model.classicBooks.isAvailable {
            let found = model.classicBooks.forPassage(book: model.location.book, chapter: model.location.chapter, start: s.start, end: s.end)
            summary.append("books on \(model.location.book) \(model.location.chapter):\(s.start): \(model.classicBooks.count(book: model.location.book, chapter: model.location.chapter, start: s.start, end: s.end)) sections; "
                           + found.map { g in "\(g.book.title) \(g.total) [" + g.hits.prefix(2).map { "\($0.place) @\($0.para)" }.joined(separator: " | ") + "]" }.joined(separator: "; "))
        }
        if case .book(_, let id?, _)? = model.libraryOpening, let section = model.classicBooks.section(id) {
            summary.append("book section: \(section.book.title) › " + section.path.map(\.title).joined(separator: " › ") + " › \(section.row.title); "
                           + "\(section.blocks.count) paragraphs; previous \(section.previous?.title ?? "-"), next \(section.next?.title ?? "-"); first: "
                           + String(section.blocks.first(where: { $0.kind != "h" })?.plain.prefix(120) ?? ""))
        }
        summary.append("sermon passages indexed: \(model.meaning.indexed("sermon")) of \(model.sermons.passageCount())")
        if let study = model.topicStudies().first {
            let html = TopicStudies.printable(study, TopicStudies.items(study), model: model)
            summary.append("study printed: \(study.title), \(html.count) characters, " + html.matches(of: #/<h2>([^<]*)</h2>/#).prefix(4).map { String($0.1) }.joined(separator: " | "))
        }
        try? summary.joined(separator: "\n").write(to: dir.appending(path: "summary.txt"), atomically: true, encoding: .utf8)
        if model.vault.isAvailable, let s = model.selection {
            let groups = model.vault.forPassage(book: model.location.book, chapter: model.location.chapter, start: s.start, end: s.end)
            save("vault-passage", VStack(alignment: .leading, spacing: 8) {
                Text("Obsidian vault on \(model.location.book) \(model.location.chapter):\(s.start)").font(.headline)
                ForEach(groups) { g in
                    Text("\(g.name) \(g.total)").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(g.items.prefix(3)) { VaultRow(card: $0) }
                }
                Spacer()
            }.padding(), width: 420, height: 1000)
        }
        // The document sheet's blocks, laid out without its scroll view (which renders blank off-screen).
        if let o = model.vaultOpening, let doc = model.vault.document(o.id) {
            let blocks = VaultText.blocks(doc.body)
            let books = model.books.map { (name: $0.name, chapters: $0.chapters) }
            let here = o.at.flatMap { at in blocks.lastIndex { if case .paragraph(_, let t?) = $0 { t <= at } else { false } } } ?? 0
            let shown = Array(blocks.enumerated()).filter { $0.offset < 3 || abs($0.offset - here) <= 3 }
            summary.append("vault document: \(doc.card.title), \(blocks.count) blocks, opened at block \(here)")
            summary.append("vault document's line: \(doc.sourceLine)")
            try? summary.joined(separator: "\n").write(to: dir.appending(path: "summary.txt"), atomically: true, encoding: .utf8)
            save("vault-document", VStack(alignment: .leading, spacing: 10) {
                Text(doc.card.described).font(.caption).foregroundStyle(Theme.accent)
                Text(doc.card.title).font(.reading(22).weight(.semibold))
                ForEach(shown, id: \.offset) { i, block in
                    VaultBlockView(block: block, title: doc.card.title, first: i == 0, books: books, highlighted: i == here,
                                   folder: model.vault.vaultFolder, path: doc.card.path)
                }
                Text(doc.sourceLine).font(.caption2).foregroundStyle(.secondary)
                Spacer()
            }.padding(18), width: 620, height: 1300)
        }
        // The open library: each tab on the selection, the devotional, the column beside the text, an open page.
        if let s = model.selection, model.openLibrary.isAvailable {
            let place = VersePlace(book: model.location.book, chapter: model.location.chapter, start: s.start, end: s.end)
            let everything = EverythingTab.gather(model, place)
            summary.append("everything on \(place.label): " + everything.map { g in
                "\(g.name) \(g.entries.count) (" + g.entries.prefix(6).map { "\($0.name) \($0.count)" }.joined(separator: ", ") + ")" }.joined(separator: " | "))
            let tabs: [(String, AnyView)] = [("everything", AnyView(EverythingTab(place: place, given: everything))),
                                             ("commentary", AnyView(CommentaryTab(place: place))), ("compare", AnyView(TranslationsTab(place: place))),
                                             ("sermons", AnyView(SermonsTab(place: place))),
                                             ("fathers", AnyView(FathersTab(place: place))), ("topics", AnyView(TopicsTab(place: place))),
                                             ("dictionary", AnyView(DictionaryTab(place: place))), ("confessions", AnyView(ConfessionsTab(place: place))),
                                             ("parallels", AnyView(ParallelsTab(place: place)))]
            for (name, view) in tabs {
                save("library-\(name)", VStack(alignment: .leading, spacing: 10) { view; Spacer(minLength: 0) }.fixedSize(horizontal: false, vertical: true).padding(), width: 420,
                     height: name == "everything" ? 8000 : 1500)
            }
        }
        let waiting = model.drafts().filter { $0.status == "pending" }
        if !waiting.isEmpty {
            save("drafts", VStack(alignment: .leading, spacing: 12) {
                Text("Drafts from Claude").font(.headline)
                ForEach(waiting, id: \.uid) { DraftCard(draft: $0); Divider() }
                Spacer(minLength: 0)
            }.padding(), width: 560, height: 900)
        }
        // The chapter's places on its map, and the journeys it tells.
        let places = model.reference.chapterPlaces(book: model.location.book, chapter: model.location.chapter)
        if !places.isEmpty {
            save("chapter-map", VStack { AtlasMap(places: places); Spacer(minLength: 0) }.padding(), width: 420, height: 340)
        }
        summary.append("map: \(places.count) places (" + places.prefix(6).map(\.name).joined(separator: ", ") + "); journeys "
                       + Atlas.toldIn(model.openLibrary, book: model.location.book, chapter: model.location.chapter).map(\.name).joined(separator: ", "))
        save("devotional", VStack { DevotionalCard(); Spacer(minLength: 0) }.padding(), width: 380, height: 760)
        save("reading", VStack { ReadingCard(); Spacer(minLength: 0) }.padding(), width: 560, height: 700)
        // Pictures and hymns for the chapter shown (their row scrolls, so a thumbnail is drawn alone).
        let book = model.location.book, chapter = model.location.chapter, lib = model.openLibrary
        let pictures = lib.pictures(book: book, chapter: chapter, start: 1, end: 999)
        summary.append("pictures in \(book) \(chapter): " + pictures.map { p in
            "\(p.title) " + (PictureCache.image(p.id, from: lib).map { "\(Int($0.size.width))×\(Int($0.size.height))" } ?? "no image")
        }.joined(separator: ", ") + "; maps " + lib.maps(book: book).map(\.title).joined(separator: ", ")
            + "; hymns " + lib.hymns(book: book, chapter: chapter, start: 1, end: 999).map(\.title).joined(separator: ", "))
        if let first = pictures.first { save("thumbnail", HStack { Thumbnail(row: first, height: 240); Spacer(minLength: 0) }.padding(), width: 420, height: 320) }
        save("daily-books", VStack { DailyBooksCard(); Spacer(minLength: 0) }.padding(), width: 620, height: 1200)
        summary.append("daily \(model.today): " + model.vault.daily(on: model.today)
            .map { "\($0.bookName) “\($0.heading ?? "-")” \($0.refs.map(\.label).joined(separator: ", "))" }.joined(separator: " | "))
        summary.append(contentsOf: model.debugSermonSummary())  // sermons he heard (SermonModel.swift)
        summary.append(contentsOf: hSummary(model))  // templates, outlines, the resume card (DebugSermonExtras.swift)
        try? summary.joined(separator: "\n").write(to: dir.appending(path: "summary.txt"), atomically: true, encoding: .utf8)
        if model.besideOpen, let id = model.besideColumns.first {
            let book = model.location.book, chapter = model.location.chapter
            let c = model.columnCommentary(id, book: book, chapter: chapter)
            let entries = c?.entries ?? []
            let current = model.readingVerse.flatMap { OpenLibrary.entry(for: $0, in: entries) }
            // The column from the entry it follows (its scroll view renders blank off-screen).
            let shown = c.map { var c = $0; c.entries = Array(entries.dropFirst(max(0, (current ?? 0) - 1))); c.overview = nil; return c }
            save("beside", VStack(alignment: .leading) {
                BesideEntries(commentary: shown, others: model.openLibrary.columnSources(book: book, chapter: chapter),
                              current: current.map { min($0, 1) }, lastVerse: model.chapter?.verses.last?.number ?? 999, choose: { _ in })
                Spacer(minLength: 0)
            }.padding(12), width: 350, height: 1500)
        }
        if let page = model.libraryOpening {
            let content: AnyView = switch page {
            case .topic(let id): AnyView(TopicPage(id: id, close: {}))
            case .article(let id): AnyView(ArticlePage(id: id, close: {}))
            case .creed(let id, let item): AnyView(CreedPage(id: id, item: item, close: {}, scroll: { _ in }))
            case .introduction(let book, let source): AnyView(IntroductionPage(book: book, source: source))
            case .domain(let language, let code): AnyView(DomainPage(language: language, code: code))
            case .sermon(let id, let at): AnyView(SermonPage(id: id, at: at, close: {}))
            case .guide(let query): AnyView(GuidePage(start: query, close: {}))
            case .studies: AnyView(TopicStudiesPage())
            case .study(let uid): AnyView(TopicStudyPage(uid: uid, close: {}))
            case .addTo(let uid): AnyView(GuidePage(start: "", into: uid, close: {}))
            case .journeys: AnyView(JourneysPage())
            case .journey(let id): AnyView(JourneyPage(id: id, close: {}))
            case .books: AnyView(BooksPage())
            case .book(let id, let section, let at): AnyView(BookPage(bookID: id, sectionID: section, at: at, close: {}))
            case .picture(let id): AnyView(PicturePage(id: id, close: {}))
            case .maps: AnyView(MapsPage())
            case .hymns: AnyView(HymnsPage())
            case .hymn(let id): AnyView(HymnPage(id: id, close: {}))
            case .otherBooks: AnyView(OtherBooksPage())
            case .language(let id, let anchor): AnyView(LanguageEntryPage(id: id, anchor: anchor, close: {}))
            case .grammar(let source): AnyView(GrammarContentsPage(source: source))
            case .harmony(nil): AnyView(HarmonyPage())
            case .harmony(let id?): AnyView(HarmonySectionPage(id: id, close: {}))
            case .synopsis(let book, let chapter, let start, let end):
                AnyView(SynopsisPage(book: book, chapter: chapter, start: start, end: end, close: {}))
            case .timeline: AnyView(BiblicalTimelinePage(close: {}))
            case .studyBoard(let id): AnyView(StudyBoardPage(initialBoardUID: id, close: {}))
            case .voiceCapture: AnyView(VoiceCapturePage(close: {}))
            case .topicalPlans: AnyView(TopicalPlanPage(close: {}))
            case .heatmap: AnyView(StudyHeatmapPage(close: {}))
            case .sermonReplay(let uid): AnyView(SermonReplayPage(sermonUID: uid, close: {}))
            case .discourseArc(let book, let chapter, let start, let end):
                AnyView(DiscourseArcPage(book: book, chapter: chapter, start: start, end: end, close: {}))
            case .bookOverview(let book, let part): AnyView(BookOverviewPage(book: book, part: part)) // w1-bookpage
            case .pictures: AnyView(PicturesPage())
            case .collection(let id): AnyView(CollectionPage(id: id))
            case .placePhoto(let id): AnyView(PlacePhotoPage(id: id))
            case .doctrine(let id): AnyView(DoctrinePage(id: id, close: {})) // w1-doctrine
            }
            // The harmony's Gospels side by side are drawn at the Mac sheet's width.
            save("library-page", VStack(alignment: .leading) { content; Spacer(minLength: 0) }.fixedSize(horizontal: false, vertical: true).padding(18),
                 width: page.isWide ? 1100 : 620, height: 1600)
        }
        if let item = model.studying, item.kind == .word {
            save("word-meanings", VStack(alignment: .leading) { WordMeaningsSection(strong: item.id, close: {}); Spacer(minLength: 0) }.padding(),
                 width: 480, height: 900)
        }
        if model.editing != nil { save("editor", NoteEditorView(), width: 420, height: 900) }
        #if os(macOS)
        if let chapter = model.chapter {
            // Every view the reader can add (Greek or Hebrew with all its rows, NASB's notes,
            // italics and headings), and proof that each verse's text came through exactly.
            var extras = model.chapterExtras(chapter)
            extras.showNotes = true
            extras.showHeadings = true
            extras.words = model.reference.chapterWords(book: chapter.book, chapter: chapter.chapter)
            extras.rows = InterlinearRows(translit: true, lemma: true, gloss: true, strong: true, parsing: true)
            let full = ChapterLayout(chapter: chapter, marks: model.marksInChapter(), notes: model.notesInChapter(), fontSize: 20, dark: false,
                                     extras: extras)
            let exact = chapter.verses.filter { !$0.missing }.allSatisfy { v in
                full.textRanges(verse: v.number, from: 0, to: (v.text as NSString).length).map { full.text.attributedSubstring(from: $0).string }
                    .joined() == v.text
            }
            let letters = full.targets.filter { if case .note = $0 { true } else { false } }.count
            let words = full.targets.count - letters
            var lines = (try? String(contentsOf: dir.appending(path: "summary.txt"), encoding: .utf8)).map { [$0] } ?? []
            lines.append("reader extras: \(chapter.book) \(chapter.chapter), verses exact: \(exact), headings: "
                         + (extras.nasb?.headings.map { "\($0.kind.rawValue)@\($0.verse)+\($0.at)" }.joined(separator: " ") ?? "none")
                         + ", footnote letters: \(letters), original words: \(words)")
            try? lines.joined(separator: "\n").write(to: dir.appending(path: "summary.txt"), atomically: true, encoding: .utf8)
            let extrasImage = NSImage(size: NSSize(width: 700, height: 2600), flipped: true) { rect in
                NSColor.white.setFill()
                rect.fill()
                full.text.draw(with: rect.insetBy(dx: 24, dy: 24), options: [.usesLineFragmentOrigin])
                return true
            }
            if let tiff = extrasImage.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appending(path: "reader-extras.png"))
            }
            for dark in [false, true] {
                let layout = ChapterLayout(chapter: chapter, marks: model.marksInChapter(), notes: model.notesInChapter(), fontSize: 20, dark: dark,
                                           covered: model.besideCovered())
                let size = NSSize(width: 700, height: 1900)
                let image = NSImage(size: size, flipped: true) { rect in
                    (dark ? NSColor.black : NSColor.white).setFill()
                    rect.fill()
                    layout.text.draw(with: rect.insetBy(dx: 24, dy: 24), options: [.usesLineFragmentOrigin])
                    return true
                }
                if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try? png.write(to: dir.appending(path: dark ? "reader-dark.png" : "reader.png"))
                }
            }
        }
        #endif
        save("cards", VStack(alignment: .leading, spacing: 12) {
            ForEach(model.notesInChapter(), id: \.uid) { NoteCard(note: $0) }
            Spacer()
        }.padding(), width: 420, height: 1100)
        save("picture", DrawingPicture(data: sample).padding(), width: 640, height: 420)
        if let request = model.drawing { save("drawing-box", DrawingSheet(request: request), width: 980, height: 720) }
        studySnapshot(model, into: dir)  // DebugScene+Study.swift
    }

    /// A handwritten-looking line: loops with pressure rising and falling.
    static var sample: DrawingData {
        var points: [[Double]] = []
        for i in 0...160 {
            let t = Double(i) / 160
            points.append([60 + t * 820, 220 + sin(t * .pi * 9) * 45 - t * 20, 0.2 + 0.7 * sin(t * .pi)])
        }
        return DrawingData(height: 600, paper: "lined", strokes: [
            .init(tool: "pen", color: "ink", size: 5, points: points),
            .init(tool: "marker", color: "gold", size: 22, points: [[80, 360, 0.5], [600, 360, 0.5]]),
            .init(tool: "pen", color: "blue", size: 4, points: [[120, 450, 0.3], [300, 470, 0.6], [520, 440, 0.9], [700, 480, 0.4]]),
        ])
    }

    /// A long page as a sermon fills one: a heading in a text box, an underline, then 60 lines of
    /// word-sized loops, the same every run.
    static var sermonPage: DrawingData {
        var seed: UInt64 = 7
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 33) / Double(1 << 31)
        }
        var strokes: [DrawingData.Stroke] = [.init(tool: "pen", color: "blue", size: 4, points: [[70, 150, 0.5], [640, 152, 0.5]])]
        for line in 0..<60 {
            let y = 230 + Double(line) * 40
            var x: Double = line % 9 == 0 ? 70 : 100
            let end = 600 + next() * 330
            while x < end {
                // Inside the page's 1000 units (DrawingFormat.checked refuses a point past them).
                let word = min(40 + next() * 90, 960 - x)
                if word < 20 { break }
                var points: [[Double]] = []
                for i in 0...24 {
                    let t = Double(i) / 24
                    points.append([x + t * word, y - 8 - sin(t * .pi * (4 + next() * 3)) * 9, 0.3 + 0.5 * sin(t * .pi)])
                }
                strokes.append(.init(tool: "pen", color: line % 9 == 0 ? "blue" : "ink", size: 3, points: points))
                x += word + 18
            }
        }
        let heading = DrawingData.Text(x: 70, y: 60, width: 700, size: 52, color: "ink", text: "Held by God — Romans 8:28–39")
        return DrawingData(height: 2700, paper: "lined", strokes: strokes, texts: [heading])
    }

    /// Lines of words as pen strokes, each letter of a handwriting-like font traced as a hand
    /// would draw it, for checking handwriting search (`handwritten=`) without a Pencil.
    static func traced(_ lines: [String]) -> DrawingData {
        let size = 54.0
        let font = CTFontCreateWithName("Noteworthy-Bold" as CFString, size, nil)
        var strokes: [DrawingData.Stroke] = []
        var points: [[Double]] = []
        func end() {
            if points.count > 1 { strokes.append(.init(tool: "pen", color: "ink", size: 3, points: points)) }
            points = []
        }
        for (row, text) in lines.enumerated() {
            let y = 90 + Double(row) * 110
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let count = CTRunGetGlyphCount(run)
                var glyphs = [CGGlyph](repeating: 0, count: count), positions = [CGPoint](repeating: .zero, count: count)
                CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
                for (glyph, at) in zip(glyphs, positions) {
                    var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 70 + at.x, ty: y)
                    guard let path = CTFontCreatePathForGlyph(font, glyph, &flip) else { continue }
                    var start: CGPoint?, last = CGPoint.zero
                    path.applyWithBlock { element in
                        let e = element.pointee
                        func add(_ p: CGPoint) { points.append([min(max(p.x, 0), 999), max(p.y, 0), 0.5]); last = p }
                        switch e.type {
                        case .moveToPoint: end(); start = e.points[0]; add(e.points[0])
                        case .addLineToPoint: add(e.points[0])
                        case .addQuadCurveToPoint:
                            let c = e.points[0], p = e.points[1], from = last
                            for i in 1...5 {
                                let t = Double(i) / 5
                                add(CGPoint(x: (1 - t) * (1 - t) * from.x + 2 * (1 - t) * t * c.x + t * t * p.x,
                                            y: (1 - t) * (1 - t) * from.y + 2 * (1 - t) * t * c.y + t * t * p.y))
                            }
                        case .addCurveToPoint:
                            let c1 = e.points[0], c2 = e.points[1], p = e.points[2], from = last
                            for i in 1...6 {
                                let t = Double(i) / 6, u = 1 - t
                                add(CGPoint(x: u * u * u * from.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * p.x,
                                            y: u * u * u * from.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * p.y))
                            }
                        case .closeSubpath: if let start { add(start) }; end()
                        @unknown default: break
                        }
                    }
                    end()
                }
            }
        }
        return DrawingData(height: max(600, 90 + lines.count * 110 + 60), paper: "lined", strokes: strokes)
    }
}
#endif
