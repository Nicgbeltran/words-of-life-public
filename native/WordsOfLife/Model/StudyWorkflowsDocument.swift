import Foundation

/// A study made into a Study document (S21, lane w1-studies): its saved answers, in the steps' order,
/// to print, save as PDF or save as Markdown through Study document's own sheet and code. The only
/// builder of study documents from a study (CROSS-LANE); a Group lesson's Handout and Leader's copy
/// are the lesson's own exports, not this. Nothing is stored: it's read from the run each time.
enum StudyRunDocument {
    enum Shape: String, CaseIterable, Identifiable {
        /// Each answered step's title and its answer.
        case outline
        /// The method and passage, the verses in full, every answer, then what was skipped or not answered.
        case summary
        var id: String { rawValue }
        var label: String { self == .outline ? "Outline" : "Summary" }
    }

    /// Sermon preparation, Whole book and Book deep dive open on Outline; the rest on Summary.
    static func defaultShape(_ builtInID: String?) -> Shape {
        ["sermon-prep", "whole-book", "book-deep-dive"].contains(builtInID ?? "") ? .outline : .summary
    }

    struct StepAnswer {
        var number: Int
        var step: StudyMethodStep
        /// The live answer's words; nil when there are none (unanswered, or its note in Trash).
        var body: String?
        var skipped: Bool
        /// The page that holds this step's work (`StudyRoleHooks.target`), where the run reaches it.
        var page: StudyRoleHooks.StepTarget? = nil
        var title: String { "\(number). \(step.title)" }
        /// Unanswered here because its page holds it (w1-wave review, finding 8): never "Not answered".
        var writtenInPage: Bool { body == nil && page != nil }
        /// "Written in Sermon preparation · Main point."
        var writtenLine: String? { page.map { "Written in \($0.page) · \($0.part)." } }
    }

    /// Each step with its answer, in the run's order. A note in Trash never goes in (Study document's rule).
    @MainActor static func answers(_ run: StudyRun, actions: StudyActions) -> [StepAnswer] {
        run.steps.enumerated().map { index, step in
            let state = actions.workflowAnswer(run.uid, step.id)
            let note = state?.noteUID.flatMap { actions.note($0) }
            let words = note.flatMap { $0.deletedAt == nil ? actions.body($0).trimmingCharacters(in: .whitespacesAndNewlines) : nil }
            return StepAnswer(number: index + 1, step: step, body: words?.isEmpty == false ? words : nil, skipped: state?.skipped ?? false,
                              page: StudyRoleHooks.target(for: run, stepID: step.id))
        }
    }

    /// The study a Study document is made from: nil once it's in Trash or gone (removed by sync), so the
    /// sheet says so instead of quietly showing the notes list's document.
    @MainActor static func liveRun(_ uid: String, actions: StudyActions) -> StudyRun? {
        guard let run = actions.workflowRun(uid), run.deletedAt == nil else { return nil }
        return run
    }

    @MainActor
    static func build(run: StudyRun, shape: Shape, title: String, actions: StudyActions, library: Library) -> StudyDocument {
        let steps = answers(run, actions: actions)
        let answered = steps.filter { $0.body != nil }
        let place = placeName(run, actions: actions)
        var sections: [StudyDocument.Section] = []
        var introduction = ""
        switch shape {
        case .outline:
            // w1-wave review, finding 8: a step its page holds is named where it was written, in its
            // place, so Sermon preparation's outline isn't empty (the words are in the page's own export).
            sections.append(.init(title: place, entries: steps.filter { $0.body != nil || $0.writtenInPage }.map {
                entry($0.title, body: $0.body ?? $0.writtenLine)
            }))
        case .summary:
            let method = actions.workflowMethods().first { $0.builtInID != nil && $0.builtInID == run.builtInID && $0.recordUID == nil }
                ?? run.methodUID.flatMap { actions.workflowMethod($0) }
            introduction = [method.map { "\($0.title): \($0.summary)" }, run.status == "done" ? "Finished." : "Under way: step \(run.stepNumber) of \(run.steps.count)."]
                .compactMap { $0 }.joined(separator: " ")
            let chapters = passageChapters(run, actions: actions, library: library)
            sections.append(.init(title: "The passage", entries: chapters.map { part in
                // One chapter: the study's own reference; a passage across chapters, each chapter's part.
                var passage = entry(chapters.count == 1 ? place : part.reference, body: nil)
                passage.type = "passage"; passage.verses = part.verses
                return passage
            }))
            sections.append(.init(title: "Answers", entries: answered.map { entry($0.title, body: $0.body) }))
            let inPage = steps.filter(\.writtenInPage)
            if !inPage.isEmpty {
                sections.append(.init(title: "Written in " + (inPage.first?.page?.page ?? "its page"),
                                      entries: inPage.map { entry($0.title, body: $0.writtenLine) }))
            }
            let open = steps.filter { $0.body == nil && !$0.writtenInPage }
            if !open.isEmpty {
                sections.append(.init(title: "Not answered", entries: open.map { entry($0.title, body: $0.skipped ? "Skipped." : "Not answered yet.") }))
            }
        }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var document = StudyDocument(title: String((name.isEmpty ? run.title : name).prefix(120)), introduction: introduction,
                                     notes: answered.count, highlights: 0, sections: sections.filter { !$0.entries.isEmpty }, showNotebook: false)
        document.countsAnswers = true
        return document
    }

    private static func entry(_ heading: String, body: String?) -> StudyDocument.Entry {
        StudyDocument.Entry(type: "note", reference: heading, quote: "", body: body, color: nil, highlightLabel: nil, notebook: nil, tags: [])
    }

    /// "Romans 8:1–4", or the sermon's title for a study on a sermon.
    @MainActor static func placeName(_ run: StudyRun, actions: StudyActions) -> String {
        if let uid = run.sermonUID { return actions.sermon(uid)?.displayTitle ?? "Sermon notes" }
        return run.anchor?.reference ?? run.title
    }

    /// The run's NASB95 verses in full, a chapter at a time (a passage that runs into the next chapter,
    /// "Romans 7:24–8:2", gives two), with each part's reference; a sermon's main passage for a study on
    /// a sermon. From the library on this device, never from memory; a chapter that isn't here is left out.
    @MainActor static func passageChapters(_ run: StudyRun, actions: StudyActions, library: Library) -> [(reference: String, verses: [StudyDocument.Verse])] {
        var book = "", chapter = 0, first = 1, endChapter = 0, last = Int.max
        if let a = run.anchor, a.resource == StudyBible.id {
            book = a.book; chapter = a.chapter; first = a.start
            if let c = a.endChapter, c > a.chapter { endChapter = c; last = a.endVerse ?? Int.max } else { endChapter = a.chapter; last = a.end }
        } else if let uid = run.sermonUID, let sermon = actions.sermon(uid),
                  let p = sermon.mainPassage ?? actions.passages(of: sermon).first?.passage {
            book = p.book; chapter = p.chapter; first = p.verse ?? 1
            if let c = p.endChapter, c > p.chapter { endChapter = c; last = p.endVerse ?? Int.max }
            else { endChapter = p.chapter; last = p.endVerse ?? (p.verse == nil ? Int.max : first) }
        } else { return [] }
        guard chapter >= 1 else { return [] }
        // At most a book's worth of chapters (Psalms has 150).
        return (chapter...min(endChapter, chapter + 149)).compactMap { number -> (reference: String, verses: [StudyDocument.Verse])? in
            guard let text = library.chapter(book, number) else { return nil }
            let low = number == chapter ? first : 1, high = number == endChapter ? last : Int.max
            let verses = text.verses.filter { $0.number >= low && $0.number <= high && !$0.missing }
                .map { StudyDocument.Verse(number: $0.number, text: $0.text, from: 0, to: 0) }
            guard let a = verses.first?.number, let b = verses.last?.number else { return nil }
            return ("\(book) \(number):\(a)" + (b == a ? "" : "–\(b)"), verses)
        }
    }
}
