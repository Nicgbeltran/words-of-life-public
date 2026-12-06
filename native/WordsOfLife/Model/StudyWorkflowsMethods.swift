import Foundation

/// The built-in methods for each of his roles (newcomer audit § 5, S19; lane w1-studies), after Read
/// closely, After the sermon and One word, whose places and steps never change. Static and never
/// stored, like those three: a run freezes its steps, so a later wording here never changes a study
/// already started. The steps are our own wording of the methods researched in the audit (Robinson,
/// Chapell, Traina, Precept and the rest), with no quotation from any book.
///
/// One place per role (the integrator, w1-studies): where a page holds the work (Sermon preparation,
/// a Group lesson, a book's Book Overview, Doctrine), the method is the guide that opens it, through
/// `StudyRoleHooks`, which the merger fills when those pages land.
extension StudyWorkflows {
    /// The IDs of the eight role methods, in the order Saved studies lists them (the front door calls
    /// them by these IDs; a daily reading method was dropped, CROSS-LANE: the iPhone's end card is that).
    static let roleMethodIDs = ["builtin:sermon-prep", "builtin:group-lesson", "builtin:whole-book", "builtin:book-deep-dive",
                                "builtin:topical", "builtin:trace-theme", "builtin:doctrine", "builtin:inductive"]

    static let roleBuiltIns: [StudyMethodChoice] = [
        .init(id: "builtin:sermon-prep", title: "Sermon preparation",
              summary: "Prepare to preach one text: its meaning first, then its main point, an outline, the manuscript and the cutting.", steps: [
            .init(id: "text", title: "The text", instruction: "Read the passage several times, once aloud. Compare the translations and note where they differ: those are places to look closely. Settle where the passage begins and ends.", opens: "compare"),
            .init(id: "flow", title: "Its flow", instruction: "Follow the clause outline. Which clause is the main one, and how do the others hang on it (because, so that, therefore)? Write the passage's argument in your own words.", opens: "clauses"),
            .init(id: "words", title: "Key words", instruction: "Choose the few words the passage turns on. Read their meanings in the Greek or Hebrew, and check each against its use here, not only its dictionary sense.", opens: "words"),
            .init(id: "book", title: "Its place in the book", instruction: "Read the book's introduction: who wrote it, to whom and why. How does this passage serve the book's purpose, and what comes just before and after it?", opens: "intro"),
            .init(id: "scripture", title: "Scripture with Scripture", instruction: "Follow the cross references that shed light on this passage. Let the clearer passages explain the harder ones, and write what they add.", opens: "crossrefs"),
            .init(id: "check", title: "Check your reading", instruction: "Only now read the commentaries. Where do they confirm your reading, and where do they correct or deepen it? Note what you must change.", opens: "commentary"),
            .init(id: "main-point", title: "Main point", instruction: "State the passage's main point in one sentence: its subject (what is it talking about?) and its complement (what is it saying about that?). Then say it again to your hearers, in words they would use."),
            .init(id: "focus", title: "Fallen-condition focus", instruction: "Name the need this text was written to meet, in its first readers and in us: the sin, weakness or trouble it speaks to. Then name the grace of God in Christ that meets it."),
            .init(id: "exegetical", title: "Exegetical outline", instruction: "Outline the passage as it stands: its own points, in its own order, each with its verses. Keep to what the text said then; no application yet."),
            .init(id: "homiletical", title: "Homiletical outline", instruction: "Turn those points into statements to your hearers, in the present tense. Each point should serve the main point; one that doesn't belongs to another sermon."),
            .init(id: "illustrate", title: "Illustrate and apply", instruction: "For each point, find what will make it clear and what it asks of the hearers. See how others have preached this text: borrow insight, not sermons.", opens: "sermonSearch"),
            .init(id: "manuscript", title: "Manuscript", instruction: "Write the sermon out in full, as you would say it: an introduction that raises the need, the points with their explanation, illustration and application, and a conclusion that brings the main point home."),
            .init(id: "cut", title: "Cut", instruction: "Read it aloud and time it. Cut what doesn't serve the main point, however good it is. Shorten long sentences and make each turn plain."),
            .init(id: "pray", title: "Pray", instruction: "Pray through the sermon: for yourself as you preach it, and for those who will hear it.")
        ], builtInID: "sermon-prep"),
        .init(id: "builtin:group-lesson", title: "Group lesson",
              summary: "Prepare a guide that helps a group find the passage for themselves, not a lecture.", steps: [
            .init(id: "yourself", title: "Study it yourself", instruction: "Read the passage several times before anything else. Write what you notice and what puzzles you: your own questions are where the group's begin."),
            .init(id: "first-readers", title: "First readers", instruction: "Learn enough of the setting to read it rightly: who wrote it, to whom, and what was happening. Keep it short; the group needs the text, not a lecture.", opens: "commentary"),
            .init(id: "main", title: "Main point", instruction: "State the passage's main point in one sentence. Every question you write should lead the group toward it."),
            .init(id: "observation", title: "Observation questions", instruction: "Write questions that send the group into the text: who, what, where, when. Tie each to a verse, and make sure the text answers it."),
            .init(id: "interpretation", title: "Interpretation questions", instruction: "Write questions about meaning: why this word, what it shows of God, how it connects with what came before and with the rest of Scripture.", opens: "crossrefs"),
            .init(id: "application", title: "Application questions", instruction: "Write questions that bring the main point into this week. Aim for about two questions that open the text for each one that applies it."),
            .init(id: "tell", title: "Tell or let them find", instruction: "Decide what you will tell the group (background they can't find in the text) and what you will let them find. Mark the questions you won't skip if time runs short."),
            .init(id: "leader", title: "Leader's notes", instruction: "Write the answers you expect, the verses that show them, and where the talk may wander. Note how long each part should take."),
            .init(id: "take-home", title: "What they take home", instruction: "Choose what the group takes away: the passage, the questions in order, and one line to remember. Keep it to one page.")
        ], builtInID: "group-lesson"),
        .init(id: "builtin:whole-book", title: "Whole book",
              summary: "See a book's shape and argument as a whole, before its verses. Start on its first chapter.", steps: [
            .init(id: "sitting", title: "Read it at a sitting", instruction: "Read the whole book in one sitting, without stopping to study. Write your first impression: what is it about, and what is its tone?"),
            .init(id: "again", title: "Read it again", instruction: "Read it through again, another day if you can, in another translation if you like. What stands out now that you know where it goes?"),
            .init(id: "titles", title: "Title each paragraph", instruction: "Give each paragraph a short title of a few words, in order, from the book's own words where you can."),
            .init(id: "divisions", title: "Group into divisions", instruction: "Group your titles into the book's main divisions. Where does the book turn? Give each division a title and its chapters."),
            .init(id: "repeated", title: "Repeated words and turns", instruction: "Search for the words and phrases that keep coming back, and note the turns (therefore, but now, from that time). What do they show of the book's argument?", opens: "search"),
            .init(id: "setting", title: "Its setting", instruction: "Now read the book's introduction for its setting only: who wrote it, to whom, when and why. Does it fit the shape you found?", opens: "intro"),
            .init(id: "purpose", title: "Purpose in one line", instruction: "Write the book's purpose in one sentence, and how each division serves it."),
            .init(id: "respond", title: "Respond", instruction: "What does this book, as a whole, ask of you?")
        ], builtInID: "whole-book"),
        .init(id: "builtin:book-deep-dive", title: "Book deep dive",
              summary: "Know one book thoroughly, paragraph by paragraph, over weeks. Start a new study for each paragraph.", steps: [
            .init(id: "intro", title: "Introduction", instruction: "Read the book's introduction: its author, readers, date, occasion and purpose. Note what to watch for as you read.", opens: "intro"),
            .init(id: "whole", title: "Read it whole", instruction: "Read the whole book through, in one sitting if you can, before working on any part of it."),
            .init(id: "outline", title: "Outline", instruction: "Outline the book in its main sections, with its headings as a start. Where does this paragraph sit in it?"),
            .init(id: "paragraph", title: "This paragraph", instruction: "Read this paragraph slowly, several times. What does it say? Write its main thought in a sentence."),
            .init(id: "questions", title: "Questions", instruction: "Write the questions it raises: words you don't understand, connections, why it says this here."),
            .init(id: "words", title: "Words", instruction: "Look up the words that matter in the Greek or Hebrew, and read how they are used elsewhere.", opens: "words"),
            .init(id: "scripture", title: "Scripture with Scripture", instruction: "Follow the cross references. Which passages help answer your questions?", opens: "crossrefs"),
            .init(id: "commentaries", title: "Commentaries last", instruction: "Now read the commentaries. Which of your questions do they answer? Where do they see something you missed?", opens: "commentary"),
            .init(id: "own-words", title: "In your words", instruction: "Write what this paragraph means in your own words, as if explaining it to a friend."),
            .init(id: "respond", title: "Respond", instruction: "What does it ask of you? When you're ready, start the next paragraph as a new study.")
        ], builtInID: "book-deep-dive"),
        .init(id: "builtin:topical", title: "Study a topic",
              summary: "Gather what the whole Bible says on a topic, read each passage in its context, group them and summarize.", steps: [
            .init(id: "question", title: "Your question", instruction: "Write the topic as a question you want answered. Start this study on a key verse for it."),
            .init(id: "topics", title: "Topics", instruction: "Open the topics on these verses and follow those on your subject. Write down the passages they list.", opens: "topics"),
            .init(id: "search", title: "Words in the Bible", instruction: "Search for the words of your topic and the words near them. Keep the passages that speak to it, not every passage that uses the word.", opens: "search"),
            .init(id: "chains", title: "Cross reference chains", instruction: "Follow the cross references from your key verses, link by link, and add what belongs.", opens: "crossrefs"),
            .init(id: "original", title: "The original word", instruction: "Find the Greek or Hebrew word behind your topic. Check its meanings in a lexicon, not a word list alone, and note where it carries your topic's sense.", opens: "words"),
            .init(id: "context", title: "Each in its context", instruction: "Read each passage with what comes before and after it. Strike any that don't speak to your topic in their own context."),
            .init(id: "group", title: "Group them", instruction: "Group the passages under a few headings in the topic study (Open Topic study, then + Heading), each a statement of what they teach together."),
            .init(id: "summarize", title: "Summarize", instruction: "Write what the Bible says on your topic in a paragraph, citing the passages under each heading. Write it as the topic study's summary (Open Topic study): it's kept there with its passages, not as a note here."),
            .init(id: "respond", title: "Respond", instruction: "What does this ask of you, or change in how you see God?")
        ], builtInID: "topical"),
        .init(id: "builtin:trace-theme", title: "Trace a theme",
              summary: "Follow a theme along the Bible's story, from where it first appears to its end.", steps: [
            .init(id: "theme", title: "The theme", instruction: "Name the theme you will follow (the temple, the king, rest, the Spirit). Start this study on a passage where it is clear."),
            .init(id: "begins", title: "Where it begins", instruction: "Search for where the theme first appears, often in Genesis. What does it mean there?", opens: "search"),
            .init(id: "covenants", title: "Along the covenants", instruction: "Follow it through the covenants: with creation, Noah, Abraham, Moses and David. What does each add or promise?", opens: "crossrefs"),
            .init(id: "prophets", title: "In the prophets", instruction: "What do the prophets and the psalms say of it? What hope do they hold out?", opens: "topics"),
            .init(id: "christ", title: "In Christ", instruction: "How do the Gospels and the letters show it fulfilled in Christ? Note the passages that quote or echo the earlier ones.", opens: "crossrefs"),
            .init(id: "end", title: "In the church and at the end", instruction: "How does it shape the church now, and how is it completed in the new creation?"),
            .init(id: "line", title: "The line", instruction: "Write the theme's line from Genesis to Revelation in a few sentences, in order, as the topic study's summary (Open Topic study; its Bible order shows the passages along the covenants)."),
            .init(id: "respond", title: "Respond", instruction: "How does seeing the whole line change how you read this passage, or how you live?")
        ], builtInID: "trace-theme"),
        .init(id: "builtin:doctrine", title: "Doctrine",
              summary: "Gather the whole Bible's teaching on one doctrine: the confessions, their proof texts and the systematic works.", steps: [
            .init(id: "doctrine", title: "The doctrine", instruction: "Name the doctrine and write what you believe of it now, in a few sentences. Start this study on a key verse for it."),
            .init(id: "confessions", title: "Confessions", instruction: "Read what the confessions say on these verses. Where do they agree, and where do they differ?", opens: "confessions"),
            .init(id: "proofs", title: "Their proof texts", instruction: "Read the proof texts in their own context. Does each passage teach what it is cited for?", opens: "crossrefs"),
            .init(id: "whole", title: "The whole Bible", instruction: "Gather the other passages on this doctrine through the topics. What do they add?", opens: "topics"),
            .init(id: "works", title: "Systematic works and sermons", instruction: "Read how theologians and preachers have set it out, through the Topic Guide's subjects. Note the distinctions they draw.", opens: "subjects"),
            .init(id: "objections", title: "Questions and objections", instruction: "Write the hardest questions and objections to this doctrine, and how Scripture answers them."),
            .init(id: "summary", title: "Summary", instruction: "Write the doctrine in a paragraph, with the passages that teach it. On the Doctrine page (Open Doctrine) tick its proof texts and save them as a topic study, then write the paragraph as that study's summary, not as a note here."),
            .init(id: "worship", title: "Worship and life", instruction: "How should this truth move you to worship, and change how you live?")
        ], builtInID: "doctrine"),
        .init(id: "builtin:inductive", title: "Inductive marking",
              summary: "Observe before you interpret: mark the key words, list and compare, then cross references, word meanings and, last, commentaries.", steps: [
            .init(id: "read", title: "Read it through", instruction: "Read the passage through without stopping. What is it about, in a phrase?"),
            .init(id: "again", title: "Read it again", instruction: "Read it again, slowly, aloud if you can. Notice who is speaking and to whom."),
            .init(id: "key-words", title: "Key words and their marks", instruction: "Choose the key words: those repeated, or that the meaning turns on. Give each one a mark (a colour or a symbol) and mark it every time it appears, its pronouns too."),
            .init(id: "lists", title: "Lists", instruction: "List what the passage says of each key word or person: what is said, done or promised."),
            .init(id: "contrasts", title: "Contrasts and comparisons", instruction: "Mark the contrasts (but, yet) and the comparisons (like, as). What do they set side by side?"),
            .init(id: "time", title: "Time and place", instruction: "Mark the time words (then, when, after, until) and the places. How do they move the passage along?"),
            .init(id: "five-w", title: "The 5 W's", instruction: "Ask who, what, when, where and why of the passage, and answer only from the text."),
            .init(id: "scripture", title: "Scripture with Scripture", instruction: "Now follow the cross references, and let Scripture explain Scripture.", opens: "crossrefs"),
            .init(id: "meanings", title: "Word meanings", instruction: "Look up the meanings of your key words in the Greek or Hebrew, as they are used here.", opens: "words"),
            .init(id: "commentaries", title: "Commentaries last", instruction: "Only now read the commentaries, to check what you found.", opens: "commentary"),
            .init(id: "application", title: "One application", instruction: "Write one specific thing you will do or believe because of this passage.")
        ], builtInID: "inductive")
    ]

    /// Start a study's headings (`groups`), built-ins by ID; his own methods come last, as "Your methods".
    static let groups: [(title: String, ids: [String])] = [
        ("Every day", ["builtin:read-closely", "builtin:inductive"]),
        ("A book", ["builtin:whole-book", "builtin:book-deep-dive"]),
        ("Words, topics and doctrine", ["builtin:one-word", "builtin:topical", "builtin:trace-theme", "builtin:doctrine"]),
        ("Teaching", ["builtin:sermon-prep", "builtin:group-lesson"]),
        ("After hearing", ["builtin:after-sermon"])
    ]

    /// The methods under Start a study's headings: each built-in under its heading, then his saved
    /// methods (copies of a built-in too) under "Your methods". A built-in no heading names (none
    /// today) goes with his, so nothing is ever left out of the menu.
    static func grouped(_ methods: [StudyMethodChoice]) -> [(title: String, methods: [StudyMethodChoice])] {
        let byID = Dictionary(methods.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var placed = Set<String>()
        var out: [(title: String, methods: [StudyMethodChoice])] = []
        for group in groups {
            let these = group.ids.compactMap { byID[$0] }
            placed.formUnion(these.map(\.id))
            if !these.isEmpty { out.append((group.title, these)) }
        }
        let rest = methods.filter { !placed.contains($0.id) }
        if !rest.isEmpty { out.append(("Your methods", rest)) }
        return out
    }

    /// The steps before the first that opens a tool: the observing steps (CROSS-LANE: inductive's
    /// "observe first" hides the commentaries while they run).
    static func observingSteps(_ steps: [StudyMethodStep]) -> [StudyMethodStep] {
        Array(steps.prefix { $0.opens == nil })
    }

    static func isObserving(_ stepID: String, in steps: [StudyMethodStep]) -> Bool {
        observingSteps(steps).contains { $0.id == stepID }
    }
}

/// A method's page, where one holds its work (CROSS-LANE: "the page is where the work lives, and the
/// method is the guide that opens it"). Page lanes don't depend on this: the merger registers
/// sermon-prep → Sermon preparation, group-lesson → Group lesson, whole-book → the book page's Whole
/// Book (`openBookOverview(book, part: .wholeBook)`: the method and the part share the name), book-deep-dive
/// → Book Overview, topical and doctrine → the topic study or Doctrine. A run of a method (or of a copy of
/// it, which keeps its origin) then shows "Open <page>" while it runs and "Finish into <page>" once
/// it's finished.
@MainActor enum StudyRoleHooks {
    struct Hook {
        /// The page's name, as the glossary has it ("Sermon preparation", "Group lesson").
        var page: String
        var open: @MainActor (AppModel, StudyRun) -> Void
        var finish: (@MainActor (AppModel, StudyRun) -> Void)?
    }

    private(set) static var hooks: [String: Hook] = [:]

    static func register(_ methodID: String, _ hook: Hook) { hooks[methodID] = hook }
    static func unregister(_ methodID: String) { hooks[methodID] = nil }

    /// The hook for a run's method: its built-in origin, by full ID. One registered by hand (a test)
    /// comes before the page's own (`pages`). None for a run whose page needs a Bible passage it
    /// hasn't got (`reachesPage`): a Group lesson started on a sermon's page has no lesson to open.
    static func hook(for run: StudyRun) -> Hook? {
        guard reachesPage(builtInID: run.builtInID, resource: run.anchor?.resource) else { return nil }
        return run.builtInID.flatMap { hooks["builtin:" + $0] ?? pages["builtin:" + $0] }
    }

    /// The methods whose page stands on a Bible passage: a preparation and a lesson are made on the
    /// run's NASB95 verses, a book's page on its book. (The topic study and Doctrine need none.)
    nonisolated static let passagePages: Set<String> = ["builtin:sermon-prep", "builtin:group-lesson",
                                                        "builtin:whole-book", "builtin:book-deep-dive"]

    /// Whether a run of `builtInID` on `resource` can reach its page (w1-wave review, finding 6). A
    /// run of a passage page's method started on a sermon's page can't: it offers no "Open <page>",
    /// no "Finish into", and no "Write in <page> · <part>", so Type and Write by hand answer every
    /// step as a note on the sermon, as they did before the pages held those steps.
    nonisolated static func reachesPage(builtInID: String?, resource: String?) -> Bool {
        guard let id = builtInID, passagePages.contains("builtin:" + id) else { return true }
        return resource == StudyBible.id
    }

    // MARK: w1-wave: the pages registered (the merger, CROSS-LANE › Role pages and their guides)

    /// Each role method's page, now that the pages have landed. Topical, Trace a theme and Doctrine
    /// keep no summary note of their own: their summary is the topic study's (their steps say so).
    static let pages: [String: Hook] = [
        "builtin:sermon-prep": Hook(page: "Sermon preparation", open: { m, run in m.openRolePage(.sermonPrep, run) },
                                    finish: { m, run in m.openRolePage(.sermonPrep, run, finished: true) }),
        "builtin:group-lesson": Hook(page: "Group lesson", open: { m, run in m.openRolePage(.groupLesson, run) },
                                     finish: { m, run in m.openRolePage(.groupLesson, run, finished: true) }),
        "builtin:whole-book": Hook(page: BookOverviewPart.wholeBook.name, open: { m, run in m.openRolePage(.wholeBook, run) },
                                   finish: { m, run in m.openRolePage(.wholeBook, run, finished: true) }),
        "builtin:book-deep-dive": Hook(page: BookOverviewPart.overview.name, open: { m, run in m.openRolePage(.bookOverview, run) },
                                       finish: { m, run in m.openRolePage(.bookOverview, run, finished: true) }),
        "builtin:topical": Hook(page: "Topic study", open: { m, run in m.openRolePage(.topicStudy, run) },
                                finish: { m, run in m.openRolePage(.topicStudy, run, finished: true) }),
        "builtin:trace-theme": Hook(page: "Topic study", open: { m, run in m.openRolePage(.topicStudy, run) },
                                    finish: { m, run in m.openRolePage(.topicStudy, run, finished: true) }),
        "builtin:doctrine": Hook(page: "Doctrine", open: { m, run in m.openRolePage(.doctrine, run) },
                                 finish: { m, run in m.openRolePage(.doctrine, run, finished: true) }),
    ]

    /// The page a role method opens.
    enum Page: Equatable {
        case sermonPrep, groupLesson, wholeBook, bookOverview, topicStudy, doctrine
    }

    /// A run's Bible passage as Prepare a Sermon… makes it (`prepareSermon`): the whole chapter has no
    /// verse, so a study on Romans 8 finds the preparation on Romans 8. Nil off the Bible (a sermon's page).
    nonisolated static func passage(_ a: Anchor, lastVerse: Int?) -> PassageRef? {
        guard a.resource == StudyBible.id, a.chapter >= 1, a.start >= 1 else { return nil }
        let whole = a.start == 1 && a.endChapter == nil && a.end == (lastVerse ?? -1)
        return PassageRef(book: a.book, chapter: a.chapter, verse: whole ? nil : a.start, endChapter: a.endChapter,
                          endVerse: a.endChapter != nil ? a.endVerse : (whole || a.end == a.start ? nil : a.end))
    }

    /// A run's passage as a group lesson keeps it (as the Group lessons page's New lesson makes it).
    nonisolated static func lessonPassage(_ a: Anchor) -> LessonPassage? {
        guard a.resource == StudyBible.id, a.chapter >= 1, a.start >= 1 else { return nil }
        return LessonPassage(book: a.book, chapter: a.chapter, start: a.start, endChapter: a.endChapter ?? a.chapter,
                             end: a.endChapter != nil ? (a.endVerse ?? 0) : a.end)
    }

    /// The topic study a run of Topical or Trace a theme fills (w1-wave review, finding 7): the one
    /// its guide made or first found (`StudyRun.topicStudyUID`), so renaming the study keeps it. A run
    /// from before that link: the live one titled as the run that no other run has claimed, so a later
    /// run on the same verse never writes into an earlier run's study. Nil when the linked one is in
    /// Trash (a new one is made) or not here (`linkedTopicStudyIsArriving`).
    static func topicStudy(for run: StudyRun, among studies: [TopicStudy], runs: [StudyRun]) -> TopicStudy? {
        if !run.topicStudyUID.isEmpty {
            return studies.first { $0.uid == run.topicStudyUID && $0.deletedAt == nil }
        }
        let claimed = Set(runs.filter { $0.uid != run.uid }.map(\.topicStudyUID).filter { !$0.isEmpty })
        return studies.first { $0.deletedAt == nil && $0.title == run.title && !claimed.contains($0.uid) }
    }

    /// The run names a topic study this device doesn't have yet (sync still bringing it): making a
    /// second one would split his headings and summary in two.
    static func linkedTopicStudyIsArriving(_ run: StudyRun, among studies: [TopicStudy]) -> Bool {
        !run.topicStudyUID.isEmpty && !studies.contains { $0.uid == run.topicStudyUID }
    }

    // MARK: w1-wave review: the steps whose work the page holds (one place to write each thing)

    /// Where a step of a hooked method is written: its page and the part of it. Such a step offers
    /// "Write in <page> · <part>" in place of Type and Write by hand, so the guide and the page never
    /// both keep a sermon's main point, a lesson's questions or a book's outline.
    enum StepTarget: Equatable, Sendable {
        case sermonPrep(SermonPrepStep)
        /// A group lesson's part, by its name on the lesson's page.
        case groupLesson(String)
        /// The book's Book Overview (its outline, its purpose).
        case bookOverview(String)
        /// The run's topic study (its headings, its summary).
        case topicStudy(String)
        /// The Doctrine page (its proof texts, kept as a topic study with its summary).
        case doctrine(String)

        var page: String {
            switch self {
            case .sermonPrep: "Sermon preparation"
            case .groupLesson: "Group lesson"
            case .bookOverview: BookOverviewPart.overview.name
            case .topicStudy: "Topic study"
            case .doctrine: "Doctrine"
            }
        }

        var part: String {
            switch self {
            case .sermonPrep(let step): step.title
            case .groupLesson(let part), .bookOverview(let part), .topicStudy(let part), .doctrine(let part): part
            }
        }

        /// The button's words: "Write in Sermon preparation · Main point".
        var label: String { "Write in \(page) · \(part)" }
    }

    /// Each hooked method's steps that write the page's own thing, by step ID. Read from the run's
    /// built-in origin, so a study started before this (its steps frozen) and a copy of the method
    /// (which keeps its origin and its step IDs) point at the page too.
    nonisolated static let stepTargets: [String: [String: StepTarget]] = [
        "builtin:sermon-prep": [
            "text": .sermonPrep(.text), "flow": .sermonPrep(.exegesis), "words": .sermonPrep(.exegesis),
            "book": .sermonPrep(.exegesis), "scripture": .sermonPrep(.exegesis), "check": .sermonPrep(.exegesis),
            "main-point": .sermonPrep(.bigIdea), "focus": .sermonPrep(.focus), "exegetical": .sermonPrep(.exegetical),
            "homiletical": .sermonPrep(.homiletical), "illustrate": .sermonPrep(.illustrations),
            "manuscript": .sermonPrep(.manuscript), "cut": .sermonPrep(.cut)
        ],
        "builtin:group-lesson": [
            "main": .groupLesson("Main point"), "observation": .groupLesson("Observation questions"),
            "interpretation": .groupLesson("Interpretation questions"), "application": .groupLesson("Application questions"),
            "tell": .groupLesson("Tell them or let them find"), "leader": .groupLesson("Leader's notes"),
            "take-home": .groupLesson("Handout")
        ],
        "builtin:whole-book": [
            "titles": .bookOverview("Outline"), "divisions": .bookOverview("Outline"), "purpose": .bookOverview("Purpose")
        ],
        "builtin:book-deep-dive": ["outline": .bookOverview("Outline")],
        "builtin:topical": ["group": .topicStudy("Headings"), "summarize": .topicStudy("Summary")],
        "builtin:trace-theme": ["line": .topicStudy("Summary")],
        "builtin:doctrine": ["summary": .doctrine("Proof texts and summary")]
    ]

    /// Where this step of a run of `builtInID` (a run's origin, without "builtin:") is written, if a page holds it.
    nonisolated static func target(builtInID: String?, stepID: String) -> StepTarget? {
        builtInID.flatMap { stepTargets["builtin:" + $0]?[stepID] }
    }

    /// Where this step of a run on `resource` is written: none when the run can't reach its page
    /// (`reachesPage`: a passage page's method started on a sermon's page).
    nonisolated static func target(builtInID: String?, stepID: String, resource: String?) -> StepTarget? {
        reachesPage(builtInID: builtInID, resource: resource) ? target(builtInID: builtInID, stepID: stepID) : nil
    }

    static func target(for run: StudyRun, stepID: String) -> StepTarget? {
        target(builtInID: run.builtInID, stepID: stepID, resource: run.anchor?.resource)
    }

    /// Whether the step panel offers Type and Write by hand: only on a step no page holds.
    nonisolated static func offersTyping(builtInID: String?, stepID: String) -> Bool {
        target(builtInID: builtInID, stepID: stepID) == nil
    }

    /// The subject a Doctrine study names (its title, or the words before " · " in it), if any.
    static func doctrineSubject(for run: StudyRun, in subjects: Subjects) -> Subjects.Subject? {
        let title = run.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let found = subjects.exactly(title) { return found }
        let head = title.components(separatedBy: " · ").first ?? ""
        guard head != title, head.caseInsensitiveCompare("Doctrine") != .orderedSame else { return nil }
        return subjects.exactly(head)
    }
}

@MainActor
extension AppModel {
    /// A role method's page for its run (w1-wave, StudyRoleHooks.pages): the preparation, lesson or
    /// topic study on the run's passage, found or made; the run's book's page; the Doctrine page. Each
    /// opener brings an open tab of it forward (one tab per item). `finished`: Finish into, the page
    /// at the place the study's last steps fill.
    func openRolePage(_ page: StudyRoleHooks.Page, _ run: StudyRun, finished: Bool = false, prepStep: SermonPrepStep? = nil) {
        guard let anchor = run.anchor else { problem = "This study has no passage to open a page on"; return }
        switch page {
        case .sermonPrep:
            let last = library.chapter(anchor.book, anchor.chapter)?.verses.last?.number
            guard let passage = StudyRoleHooks.passage(anchor, lastVerse: last) else { problem = "Start the study on a Bible passage first"; return }
            openSermonPrep(on: passage, step: prepStep ?? (finished ? .manuscript : nil))
        case .groupLesson:
            guard let passage = StudyRoleHooks.lessonPassage(anchor) else { problem = "Start the study on a Bible passage first"; return }
            // The lesson on that passage, never a second one.
            if let found = actions.lessons().first(where: { $0.passage == passage }) { openLesson(found.uid); return }
            var made: Lesson?
            if save({ made = try actions.makeLesson(passage: passage, library: library) }), let made { openLesson(made.uid) }
        case .wholeBook, .bookOverview:
            // A sermon's page names no Bible book (finding 6: its hook is withheld too).
            guard anchor.resource == StudyBible.id else { problem = "Start the study on a Bible passage first"; return }
            openBookOverview(anchor.book, part: page == .wholeBook ? .wholeBook : .overview)
        case .topicStudy:
            // w1-wave review, finding 7: by the run's own link to its study, never only its title.
            let studies = actions.topicStudies()
            if StudyRoleHooks.linkedTopicStudyIsArriving(run, among: studies) {
                problem = "This study's topic study is still arriving on this device"; return
            }
            if let found = StudyRoleHooks.topicStudy(for: run, among: studies, runs: actions.workflowRuns(includeRemoved: true)) {
                // A run from before the link: linked now, so a rename keeps it.
                if run.topicStudyUID != found.uid, run.deletedAt == nil { save { try actions.linkWorkflowTopicStudy(run, to: found.uid) } }
                openRolePage(library: .study(found.uid))
                return
            }
            let item = StudyItem(kind: "passage", locator: ["book": anchor.book, "chapter": anchor.chapter, "start": anchor.start,
                                                            "end": anchor.endChapter == nil ? anchor.end : (library.chapter(anchor.book, anchor.chapter)?.verses.last?.number ?? anchor.start)],
                                 snapshot: [:], addedAt: "")
            var made: TopicStudy?
            // Made, then linked to the run: a link that fails still opens what was made (the next
            // press finds it by its title, unclaimed, and links it then).
            save {
                let study = try actions.createStudy(title: run.title, query: "", introduction: "", items: anchor.resource == StudyBible.id ? [item] : [], library: library)
                made = study
                if run.deletedAt == nil { try actions.linkWorkflowTopicStudy(run, to: study.uid) }
            }
            if let made {
                openRolePage(library: .study(made.uid))
            }
        case .doctrine:
            // w1-wave review: the doctrine the study names, when it names one; else an open Doctrine
            // tab brought forward; else the subjects to choose from.
            if let subject = StudyRoleHooks.doctrineSubject(for: run, in: subjects) {
                openRolePage(library: .doctrine(subject.id))
            } else if !Device.isPhone, let open = tiles.allTabs.first(where: Self.isDoctrineTab) {
                openPage(TabPage(id: open) ?? .library(.doctrine("")))
            } else {
                openRolePage(library: .doctrine(""))
            }
        }
    }

    /// A Doctrine page's tab, on any subject.
    nonisolated static func isDoctrineTab(_ id: String) -> Bool {
        if case .library(.doctrine)? = TabPage(id: id) { return true }
        return false
    }

    /// A step's "Write in <page> · <part>" (w1-wave review, StudyRoleHooks.StepTarget): the page that
    /// holds that step's work, at that part where the page can go to one.
    func openStepTarget(_ target: StudyRoleHooks.StepTarget, _ run: StudyRun) {
        switch target {
        case .sermonPrep(let step): openRolePage(.sermonPrep, run, prepStep: step)
        case .groupLesson: openRolePage(.groupLesson, run)
        case .bookOverview: openRolePage(.bookOverview, run)
        case .topicStudy: openRolePage(.topicStudy, run)
        case .doctrine: openRolePage(.doctrine, run)
        }
    }
}
