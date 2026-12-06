import Foundation
import Observation
import SwiftData

// The study column, the desk beside the chapter (docs/redesign.md › The study column; decision
// 80): his writing on the verses he's on, then four research tabs (Cross refs, Commentary, Context,
// Words) that each keep their place. Here is the column's state in one window and the logic its
// views use, kept out of the views so it's tested; the views are Views/ResearchTabs.swift,
// Views/YourWriting.swift and Views/CommentaryInFull.swift. Cross refs come first and open first
// since 2026-10-16 (the author: "Especially for a verse, I want to know all the cross-references for
// every verse. That's more important to me than the Greek"); the Greek and Hebrew are last.

/// The selected verses, as the column and the library's sections take them.
struct VersePlace: Hashable {
    var book: String
    var chapter: Int
    var start: Int
    var end: Int
    var label: String { "\(book) \(chapter):\(start)" + (end != start ? "–\(end)" : "") }
    /// "8:28", "8:28–30".
    var verses: String { "\(chapter):\(start)" + (end != start ? "–\(end)" : "") }
    /// As a heading names it: "Romans 8:28", "Psalm 23:1".
    var name: String { (book == "Psalms" ? "Psalm" : book) + " " + verses }
}

/// The research tabs under his writing, in their order: the cross references first, the Greek and
/// Hebrew last.
enum ResearchTab: String, CaseIterable, Identifiable, Sendable {
    case crossrefs, commentary, context, words

    var id: String { rawValue }

    /// The tabs this device shows: on the Mac and the iPad a verse's cross references are in the
    /// commentary tab's band (lane Cross refs in the column), so Cross refs is the iPhone's alone.
    @MainActor static var shown: [ResearchTab] { AppModel.crossRefsInColumn ? [.commentary, .context, .words] : allCases }

    var title: String {
        switch self {
        case .commentary: "Commentary"
        case .words: "Words"
        case .crossrefs: "Cross refs"
        case .context: "Context"
        }
    }

    /// The tab's accessibility identifier: the study strip's chips had these, and the UI tests
    /// find the tabs by them ("strip-words", "strip-crossrefs"…).
    var identifier: String { "strip-" + rawValue }

    /// The tab that holds a section of the notes pane as it was (VerseStudyStrip's ids; DebugScene's
    /// `jump=`), nil for a note or another id.
    static func holding(_ section: String) -> ResearchTab? {
        switch section {
        case "study-library": .commentary
        case "study-words", "study-variants": .words
        case "study-crossrefs": .crossrefs
        case "study-context": .context
        default: nil
        }
    }
}

/// What the tabs hold on the verses, for their labels ("Commentary 47 · Barnes · 8:28").
struct ResearchSummary: Equatable {
    /// Commentaries with a note on the verses (Spurgeon's expositions one more); nil without the library.
    var commentaries: Int?
    var commentary = ""
    var words: Int?
    var word = ""
    var crossrefs: Int?
    var crossref = ""
    var people = 0, places = 0, hymns = 0, pictures = 0
    var context: Int { people + places + hymns + pictures }

    func count(_ tab: ResearchTab) -> Int? {
        switch tab {
        case .commentary: commentaries
        case .words: words
        case .crossrefs: crossrefs
        case .context: context > 0 ? context : nil
        }
    }
}

/// The study column in one window (AppModel.studyColumn): the tab showing, the tabs kept alive so
/// each keeps its place, the verses it's locked on, the commentary's verse when it's been stepped,
/// and the commentary being read in full. View state only: nothing here is the study.
@MainActor
@Observable
final class StudyColumnState {
    var workflowUID: String?
    static let tabKey = "studyColumnTab"
    /// Set once the tab kept from before Cross refs came first has been moved to Cross refs.
    static let crossrefsFirstKey = "studyColumnTab.crossrefsFirst"
    /// The new note Write by hand opened with its handwritten page (its `workLineage`): closing the
    /// page with nothing written closes the note too (AppModel.closeDrawingBox), as it never was.
    var handwritingNote: String?

    /// The research tab showing, kept on this device with the windows' other view settings.
    var tab: ResearchTab = StudyColumnState.savedTab() {
        didSet {
            // A tab this device doesn't show (Cross refs on the Mac and the iPad): Commentary.
            if !ResearchTab.shown.contains(tab) { tab = .commentary }
            // Both stay alive: going to Words and back keeps Barnes where it was.
            visited.insert(oldValue)
            visited.insert(tab)
            if tab != oldValue { AppModel.viewDefaults.set(tab.rawValue, forKey: Self.tabKey) }
        }
    }
    /// The tabs shown in this window, kept (and scrolled where they were) while another shows.
    var visited: Set<ResearchTab> = []
    /// The verses the column is locked on (the head's lock): it stays there while others are selected.
    var pinned: VersePlace?
    /// The commentary stepped to a neighbouring verse ("Barnes on 8:29 ›") from the column's verses.
    var stepped: Step?
    struct Step: Equatable {
        var from: VersePlace
        var to: VersePlace
    }
    /// Your writing folded away so a source read in full has the column.
    var readingInFull = false
    /// Your writing showing every note in the chapter, not only those on the verses.
    var wholeChapter = false
    /// A section asked for from outside the column (VerseStudyStrip's ids, a note's uid), which the
    /// tab holding it scrolls to.
    var scrollTarget: String?
    /// The tabs' labels, worked out once for each place and commentary.
    @ObservationIgnored var summaryCache: (key: String, summary: ResearchSummary)?
    /// His notes on verses with each word, worked out once after each change to the study.
    @ObservationIgnored var wordNotesCache: (revision: Int, counts: [String: Int])?
    /// The writing on the page on the column's verses, worked out once for each place and change.
    @ObservationIgnored var pageMarksCache: (key: String, marks: PageMarksHere)?

    /// The tab kept on this device, Cross refs at first. Once, on the first launch after Cross refs
    /// came first, the tab kept from before (Commentary, as it was at first) is moved to Cross refs.
    static func savedTab(_ defaults: UserDefaults = AppModel.viewDefaults) -> ResearchTab {
        if !defaults.bool(forKey: crossrefsFirstKey) {
            defaults.set(true, forKey: crossrefsFirstKey)
            if defaults.string(forKey: tabKey) != nil { defaults.set(ResearchTab.crossrefs.rawValue, forKey: tabKey) }
        }
        let kept = ResearchTab(rawValue: defaults.string(forKey: tabKey) ?? "") ?? .crossrefs
        // Cross refs kept on the Mac or the iPad, where it's the commentary tab's band now: Commentary.
        return ResearchTab.shown.contains(kept) ? kept : .commentary
    }

    /// The verses the commentary is on: where it was stepped to from these verses, else these.
    func commentaryPlace(for place: VersePlace) -> VersePlace {
        if let stepped, stepped.from == place { return stepped.to }
        return place
    }

    func step(from place: VersePlace, to next: VersePlace) {
        stepped = next == place ? nil : Step(from: place, to: next)
    }
}

/// What's written on the Bible's page itself on some verses, for Your writing: ink on the words
/// (underlines, circles, other marks) and writing beside them in the margin lane or under them in
/// room (PageWriting). Writing on the page is his writing too: Your writing never says "none yet"
/// while there's any (the plain study walkthrough's finding 6, 2026-10-16).
struct PageMarksHere: Equatable {
    var underlines = 0
    var circles = 0
    var marks = 0
    /// The verses with writing beside them (margin sections) and under them (rooms), in order.
    var beside: [Int] = []
    var under: [Int] = []

    var isEmpty: Bool { underlines + circles + marks == 0 && beside.isEmpty && under.isEmpty }
    /// The first verse with any of it, to go to.
    var first: Int? { (inkVerses + beside + under).min() }
    /// The verses the ink starts on (for `first`).
    var inkVerses: [Int] = []

    /// From a chapter's ink and page writing, those on `start`…`end`: ink on its first verse there,
    /// a margin section level with its first verse, room under its last; empty writing isn't counted.
    static func on(start: Int, end: Int, inks: [(kind: InkKind, start: Int, end: Int)],
                   writings: [(place: PageWritings.Place, start: Int, end: Int, empty: Bool)]) -> PageMarksHere {
        var here = PageMarksHere()
        for ink in inks where ink.start <= end && ink.end >= start {
            switch ink.kind {
            case .underline: here.underlines += 1
            case .loop: here.circles += 1
            case .free: here.marks += 1
            }
            here.inkVerses.append(max(ink.start, start))
        }
        for w in writings where !w.empty {
            switch w.place {
            case .margin where w.start >= start && w.start <= end: here.beside.append(w.start)
            case .room where w.end >= start && w.end <= end: here.under.append(w.end)
            default: break
            }
        }
        here.beside = Array(Set(here.beside)).sorted()
        here.under = Array(Set(here.under)).sorted()
        here.inkVerses.sort()
        return here
    }

    /// "On the page: 1 underline · writing under 8:2" (nil when there's none).
    func line(chapter: Int) -> String? {
        guard !isEmpty else { return nil }
        func count(_ n: Int, _ one: String) -> String? { n == 0 ? nil : n == 1 ? "1 \(one)" : "\(n) \(one)s" }
        func verses(_ list: [Int]) -> String {
            list.count <= 2 ? list.map { "\(chapter):\($0)" }.joined(separator: " and ") : "\(list.count) verses"
        }
        let parts = [count(underlines, "underline"), count(circles, "circle"), count(marks, "mark"),
                     beside.isEmpty ? nil : "writing beside " + verses(beside),
                     under.isEmpty ? nil : "writing under " + verses(under)].compactMap { $0 }
        return "On the page: " + parts.joined(separator: " · ")
    }
}

/// The column's pure logic, tested in StudyColumnTests.
enum StudyColumn {
    /// "Gen 50:20 +4": the first of several, and how many more.
    static func more(_ first: String, _ count: Int) -> String {
        count > 1 ? "\(first) +\(count - 1)" : first
    }

    /// A passage in short: "Gen 50:20", "1Sam 3:4–6" (the passage picker's book names).
    static func short(_ book: String, _ chapter: Int, _ start: Int, _ end: Int) -> String {
        "\(PassagePicking.abbreviation(book)) \(chapter):\(start)" + (end > start ? "–\(end)" : "")
    }

    /// A work's licence in a line, up to its first "." or ";" outside brackets: "Public domain
    /// (1832–1885)" from Barnes's, which goes on to say where each Testament's text came from.
    /// The whole credit stays under the text (OpenLibrary.credit).
    static func licenceLine(_ licence: String) -> String {
        var line = "", depth = 0
        let characters = Array(licence)
        for (i, c) in characters.enumerated() {
            if c == "(" { depth += 1 }
            if c == ")" { depth = max(0, depth - 1) }
            if depth == 0, c == ";" || (c == "." && (i + 1 == characters.count || characters[i + 1] == " ")) { break }
            line.append(c)
        }
        line = line.trimmingCharacters(in: .whitespaces)
        return line.count > 70 ? String(line.prefix(69)) + "…" : line
    }

    /// The verse before or after these (one verse), within the chapter's `last` verse.
    static func neighbour(of place: VersePlace, by offset: Int, last: Int) -> VersePlace? {
        let verse = offset < 0 ? place.start + offset : place.end + offset
        guard verse >= 1, verse <= last else { return nil }
        return VersePlace(book: place.book, chapter: place.chapter, start: verse, end: verse)
    }

    /// Where a comment is, for its capsule: "on 8:28", "on 8:28–30", "on 8:26 and following".
    static func span(chapter: Int, verse: Int, last: Int) -> String {
        if verse <= 1 && last >= 999 { return "on chapter \(chapter)" }
        if last >= 999 { return "on \(chapter):\(verse) and following" }
        return "on \(chapter):\(verse)" + (last > verse ? "–\(last)" : "")
    }

    /// The first commentaries to show as chips: the one chosen, those chosen lately, then the
    /// library's order; `most` of them.
    static func picks(_ ids: [String], chosen: String, recent: [String], most: Int) -> [String] {
        var out: [String] = []
        for id in [chosen] + recent + ids where ids.contains(id) && !out.contains(id) {
            out.append(id)
            if out.count == most { break }
        }
        return out
    }

    /// The commentaries chosen lately (newest first), kept as one line in the device's settings.
    static func remembering(_ id: String, in recent: String, most: Int = 6) -> String {
        ([id] + recent.split(separator: ",").map(String.init).filter { $0 != id && !$0.isEmpty }).prefix(most).joined(separator: ",")
    }
}

extension AppModel {
    /// The verses the study column is on: those it's locked on, else the verses selected in the Bible.
    var columnPlace: VersePlace? {
        if let pinned = studyColumn.pinned { return pinned }
        guard currentBook == nil, let s = selection else { return nil }
        return VersePlace(book: location.book, chapter: location.chapter, start: s.start, end: s.end)
    }

    /// Live notes on Scripture in a chapter, in verse order (`notesInChapter` for any chapter: the
    /// column can be locked on verses the reader has left).
    func scriptureNotes(book: String, chapter: Int) -> [Note] {
        notesAt(book: book, chapter: chapter)
    }

    /// How many of his notes are on verses with each word, by Strong's number (its first five
    /// characters, as WordMatch compares them), for the Words tab. Worked out again only after
    /// the study changes.
    func wordNoteCounts() -> [String: Int] {
        if let cached = studyColumn.wordNotesCache, cached.revision == revision { return cached.counts }
        var counts: [String: Int] = [:]
        if reference.hasWords {
            let studyBibleID = StudyBible.id  // #Predicate takes a value, not a static
            for note in actions.fetch(Note.self, #Predicate { $0.deletedAt == nil && $0.resource == studyBibleID }) {
                let words = reference.verseWords(book: note.book, chapter: note.chapter, start: max(1, note.start), end: max(note.start, note.end, 1))
                for strong in Set(words.flatMap(\.words).map { String($0.strong.prefix(5)) }) where !strong.isEmpty {
                    counts[strong, default: 0] += 1
                }
            }
        }
        studyColumn.wordNotesCache = (revision, counts)
        return counts
    }

    /// The words of the verses as the commentaries quote them (the KJV's when the library has it,
    /// and NASB95's), for finding a note's lemma head (CommentaryText).
    func quotedWords(book: String, chapter: Int, start: Int, end: Int) -> CommentaryText.Quoted {
        let first = max(1, start), last = min(max(first, end), first + 11)
        var texts = (first...last).compactMap { library.verseText(book, chapter, $0) }
        openLibrary.query("SELECT text FROM bible WHERE source='KJV' AND book=? AND chapter=? AND verse BETWEEN ? AND ?",
                          [book, chapter, first, last]) { texts.append($0.text(0)) }
        return CommentaryText.Quoted(texts)
    }

    /// What's written on the page itself on the column's verses (or, with none, the whole chapter):
    /// ink on the words and writing beside or under them, his writing as much as his notes.
    func pageMarks(_ place: VersePlace?) -> PageMarksHere {
        let book = place?.book ?? location.book, chapter = place?.chapter ?? location.chapter
        let start = place?.start ?? 1, end = place?.end ?? Int.max
        let key = "\(book)|\(chapter)|\(start)|\(end)|\(revision)|\(inkRevision)|\(writingRevision)"
        if let cached = studyColumn.pageMarksCache, cached.key == key { return cached.marks }
        let marks = PageMarksHere.on(
            start: start, end: end,
            inks: actions.inks(book: book, chapter: chapter).map { ($0.inkKind, $0.start, $0.end) },
            writings: actions.pageWritings(book: book, chapter: chapter).map { ($0.kind, $0.start, $0.end, $0.isEmpty) })
        studyColumn.pageMarksCache = (key, marks)
        return marks
    }

    /// The drawing box closed with nothing kept (its Close, or Cancel's Discard): when it was Write by
    /// hand's new note and that note is still untouched (no words, title or drawing, not a draft), the
    /// note closes with it, rather than leaving an empty "New note" open in the column (the plain
    /// study walkthrough's finding 7, 2026-10-16). A note with anything in it stays open as it was.
    func closeDrawingBox() {
        if let request = drawing { finishDrawingRecovery(request) }
        drawing = nil
        defer { studyColumn.handwritingNote = nil }
        guard let e = editing, let lineage = e.workLineage, lineage == studyColumn.handwritingNote,
              e.noteUID == nil, e.draftUID == nil, e.workflowRunUID == nil, e.sermonPart == nil,
              e.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              e.titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        editing = nil
    }

    /// What each research tab holds on the verses (or, with none, the chapter), for the tab bar.
    func researchSummary(_ place: VersePlace?, commentary chosen: String) -> ResearchSummary {
        let book = place?.book ?? location.book, chapter = place?.chapter ?? location.chapter
        let key = "\(book)|\(chapter)|\(place?.start ?? 0)|\(place?.end ?? 0)|\(chosen)"
        if let cached = studyColumn.summaryCache, cached.key == key { return cached.summary }
        var s = ResearchSummary()
        let (start, end) = place.map { ($0.start, $0.end) } ?? (1, 999)
        if let place {
            if openLibrary.isAvailable {
                let coverage = openLibrary.coverage(book: book, chapter: chapter, start: start, end: end)
                let expounded = sermons.expounded(book: book, chapter: chapter, start: start, end: end)
                s.commentaries = coverage.values.filter { $0.onVerses > 0 }.count + (expounded ? 1 : 0)
                let short = chosen == Sermons.expositions.id ? Sermons.expositions.short
                    : openLibrary.sources(kind: "commentary").first { $0.id == chosen }?.short ?? ""
                s.commentary = [short, place.verses].filter { !$0.isEmpty }.joined(separator: " · ")
            }
            if reference.hasWords {
                let words = reference.verseWords(book: book, chapter: chapter, start: start, end: end).flatMap(\.words)
                s.words = words.count
                if let first = words.first {
                    s.word = StudyColumn.more(first.original, words.count)
                }
            }
            if reference.hasCrossrefs {
                // All of them: the tab lists every one.
                let count = reference.crossReferenceCount(book: book, chapter: chapter, start: start, end: end)
                s.crossrefs = count
                if let first = reference.crossReferences(book: book, chapter: chapter, start: start, end: end, limit: 1).first {
                    s.crossref = StudyColumn.more(StudyColumn.short(first.book, first.chapter, first.start, first.end), count)
                }
            }
        }
        if reference.hasPeople {
            let here = reference.inChapter(book: book, chapter: chapter)
            func named(_ entries: [(item: ReferenceData.Item, verses: [Int])]) -> Int {
                place == nil ? entries.count : entries.filter { $0.verses.contains { $0 >= start && $0 <= end } }.count
            }
            s.people = named(here.people)
            s.places = named(here.places)
        }
        if openLibrary.isAvailable {
            s.hymns = openLibrary.hymns(book: book, chapter: chapter, start: start, end: end).count
            s.pictures = openLibrary.pictures(book: book, chapter: chapter, start: start, end: end).count
        }
        s.pictures += reference.chapterPhotos(book: book, chapter: chapter).count
        studyColumn.summaryCache = (key, s)
        return s
    }
}
