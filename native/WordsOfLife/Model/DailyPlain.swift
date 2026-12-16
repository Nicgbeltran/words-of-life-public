import Foundation

/// Lane daily-plain (W1-42): what Add 30 days would do to a plan's pace, shown before it's done, from
/// the same end-date rule `changePlan` uses. It reschedules; it never marks a chapter read.
extension Daily {
    /// A plan's end after adding days: from its end, or from yesterday when that has already passed
    /// (an overdue plan starts again from today), as `StudyActions.changePlan` does.
    static func extendedEnd(_ endOn: String, by days: Int, today: String) -> String {
        Day.adding(days, to: max(endOn, Day.adding(-1, to: today)))
    }

    struct Pace: Equatable {
        /// Chapters (or readings) still to read.
        var left: Int
        /// Days from today to the plan's last day, today included (0 when it has passed).
        var days: Int
        /// Chapters a day to finish on its last day (all that's left when no days remain).
        var perDay: Int
        var endOn: String
    }

    /// Over its reading days (lane Plan reading days: its weekdays, less the days skipped; every day
    /// when it has none), the one rule Add 30 days and Reading days… both use.
    static func pace(left: Int, endOn: String, today: String, schedule: ReadingSchedule = ReadingSchedule()) -> Pace {
        let days = today <= endOn ? schedule.count(from: today, to: endOn) : 0
        let perDay = days > 0 ? Int((Double(left) / Double(days)).rounded(.up)) : left
        return Pace(left: left, days: days, perDay: perDay, endOn: endOn)
    }

    /// The pace now and with `days` more, for the plan's Add 30 days preview.
    static func pacePreview(left: Int, endOn: String, adding days: Int, today: String,
                            schedule: ReadingSchedule = ReadingSchedule()) -> (now: Pace, after: Pace) {
        (pace(left: left, endOn: endOn, today: today, schedule: schedule),
         pace(left: left, endOn: extendedEnd(endOn, by: days, today: today), today: today, schedule: schedule))
    }
}

/// Lane daily-plain (W1-41): the Bible map's cells and its year line, worked out once per change of
/// the study (a task in BibleMap), so its body only draws them: no fetch, no per-cell counting.
extension Daily {
    struct MapCell: Hashable {
        var chapter: Int
        var level: Int
        var title: String
    }

    struct MapRow: Hashable, Identifiable {
        var book: String
        var cells: [MapCell]
        var id: String { book }
    }

    struct MapSummary: Equatable {
        var rows: [MapRow]
        /// "N chapters this year, on N days".
        var yearChapters: Int
        var yearDays: Int
    }

    /// `notes` colours by notes and highlights (from `counts`, StudyActions.chapterCounts' NASB95 and
    /// live-note figures), otherwise by days read.
    static func mapSummary(books: [(name: String, chapters: Int)], reads: [String: Set<String>],
                           counts: [String: (notes: Int, highlights: Int)], notes: Bool, year: String) -> MapSummary {
        let rows = books.map { book in
            MapRow(book: book.name, cells: (1...max(1, book.chapters)).map { n in
                let key = "\(book.name)|\(n)"
                let days = reads[key] ?? []
                let count = counts[key] ?? (0, 0)
                return MapCell(chapter: n, level: mapLevel(notes ? count.notes + count.highlights : days.count),
                               title: mapTitle(book.name, n, days: days, notes: count.notes, highlights: count.highlights, all: notes))
            })
        }
        let thisYear = reads.values.flatMap { $0 }.filter { $0.hasPrefix(year) }
        return MapSummary(rows: rows, yearChapters: thisYear.count, yearDays: Set(thisYear).count)
    }
}

/// Lane daily-plain (W1-53): the import review's study objects in words ("Reading plans",
/// "Notes on books"), for display only; the review keeps the archive's own section keys, and shows
/// one it doesn't know as it is.
enum StudyImportNames {
    static let names: [String: String] = [
        "notes": "Notes", "revisions": "Note versions", "highlights": "Highlights", "bookmarks": "Bookmarks",
        "notebooks": "Notebooks", "notebook_items": "Notes in notebooks", "tags": "Tags", "tag_items": "Tagged items",
        "reading_log": "Chapters read", "reading_plans": "Reading plans", "memory_verses": "Memory verses",
        "review_items": "Daily Review items", "reviews": "Daily Review answers", "drafts": "Drafts from Claude",
        "drawings": "Handwritten pages", "scripture_ink": "Ink on the Bible", "ink": "Ink", "page_writing": "Writing on the page",
        "note_attachments": "Notes attached to passages", "passage_links": "Passage links", "clippings": "Clippings",
        "saved_filters": "Saved filters", "places": "Reading places", "commentary_reads": "Commentary read",
        "commentary_order": "Commentary templates", "style_presets": "Highlight styles", "study_setups": "Study setups",
        "study_workflows": "Studies", "topic_studies": "Topic studies", "topic_study_items": "Topic study items", "study_boards": "Study boards", "book_outline": "Book outlines", "discourse_arcs": "Discourse arcs", "marked_words": "Words highlighted through a book" /* w1-inductive */,
        "outlines": "Outlines", "templates": "Templates", "corrections": "Handwriting corrections",
        "lessons": "Group lessons",  // Lane w1-lesson
        "manuscripts": "Manuscripts", "preps": "Sermon preparations", "questions": "Lesson questions", "writing": "Words",  // w1-wave
    ]
    static let groups: [String: String] = [
        "book_study": "on books", "sermon_study": "in sermons", "prayer_study": "for Prayer", "question_study": "for questions",
        "handwriting": "for handwriting",
        "manuscripts": "in manuscripts", "sermon_prep": "in sermon preparations", "lessons": "in group lessons",  // w1-wave
    ]

    static func label(_ section: String) -> String {
        let parts = section.split(separator: ".").map(String.init)
        guard let last = parts.last, let name = names[last] else { return section }
        guard parts.count > 1 else { return name }
        guard let group = groups[parts[0]] else { return section }
        return name + " " + group
    }
}
