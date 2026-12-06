import Foundation

/// "Try one verse" (idea 5 of docs/newcomer-walkthrough.md): a short, optional walk through
/// studying a verse of his own choosing: choose it, give it a colour, write a note, read a related
/// passage, read a commentary. Each step says whether it writes to the study, moves on by itself
/// once it's done (or by Skip), and the walk can be ended at any step. It only teaches what's
/// there; nothing in it is study data, and it isn't kept (a walk is begun again from the start).
///
/// Offered once, by the first-use tips, to a study with no notes yet; Help › Try One Verse begins
/// it any time. Never shown unasked to a study already in use.
struct Walkthrough: Equatable {
    enum Step: Int, CaseIterable {
        case choose, mark, note, related, commentary, respond, practice, done
    }

    var step: Step = .choose
    /// The verse chosen at the first step (none if it was skipped).
    var place: AppModel.Location?
    var verse: Int?
    var startedAt = Date.now
    /// A related passage was looked at (PassagePeek's appearing).
    var peeked = false

    /// What the reader and the study show now, for moving on.
    struct Seen {
        var location: AppModel.Location
        var selected: Int?
        /// A highlight, and a note, made since the walk began on the chosen verse (any verse
        /// when none was chosen).
        var marked = false
        var noted = false
        var commentaryOpen = false
        var responded = false
        var practiceWritten = false
    }

    /// Moves on past every step now done. A step done before its turn (a note written before a
    /// colour) counts when its turn comes.
    mutating func advance(_ seen: Seen) {
        while step != .done, done(step, seen) {
            if step == .choose, let verse = seen.selected {
                place = seen.location
                self.verse = verse
            }
            step = Step(rawValue: step.rawValue + 1) ?? .done
        }
    }

    private func done(_ step: Step, _ seen: Seen) -> Bool {
        switch step {
        case .choose: seen.selected != nil
        case .mark: seen.marked
        case .note: seen.noted
        case .related: peeked
        case .commentary: seen.commentaryOpen
        case .respond: seen.responded
        case .practice: seen.practiceWritten
        case .done: true
        }
    }

    mutating func skip() {
        step = Step(rawValue: step.rawValue + 1) ?? .done
    }

    /// The chosen verse's name ("Romans 8:28"), or "the verse" before one is chosen.
    var verseName: String {
        guard let place, let verse else { return "the verse" }
        return "\(place.book) \(place.chapter):\(verse)"
    }

    /// What a step says: its words, and whether doing it writes to the study (said plainly, so
    /// trying the app never leaves something behind unknowingly).
    func words(mac: Bool) -> (title: String, text: String, writes: Bool?) {
        let tap = mac ? "click" : "tap"
        switch step {
        case .choose:
            return ("Choose a verse", "Any verse you'd like to study: \(tap) its number in the chapter.", nil)
        case .mark:
            return ("Give \(verseName) a colour", "Choose a colour in the bar under the chapter. It's kept in your study; "
                    + (mac ? "Undo (⌘Z)" : "Undo") + " or the eraser takes it off again.", true)
        case .note:
            return ("Write a note on it", "Add note, a sentence or two of your own, then Save note. It's kept in your study, "
                    + "and shows at \(verseName) from now on.", true)
        case .related:
            // On the Mac and the iPad the list is the commentary tab's band (lane Cross refs in the column).
            return ("Read a related passage", "Cross refs, among the selected verse's actions (or in their More), lists the passages "
                    + (Device.isPhone ? "that speak to it; \(tap) one: it opens here, without leaving the chapter."
                       : "that speak to it at the top of the commentary tab; \(tap) one: it opens beside the chapter."), false)
        case .commentary:
            return ("Read a commentary", (Device.isPhone ? "⋯ › Commentary at the page's head" : "The commentary button at the page's head")
                    + " opens one beside the text; it follows the verse you're reading.", false)
        case .respond:
            return ("Respond in prayer · optional", "Respond in prayer opens space for your own words on \(verseName). Save response keeps a note; it does not record Prayed or enroll the prayer. Skip is fine.", true)
        case .practice:
            return ("Carry into practice · optional", "Write an action you want to carry from \(verseName), or Skip. Saving keeps an action in your study, without creating or completing a task.", true)
        case .done:
            return ("That's a verse studied", "Choose, mark, write, compare, read a commentary: the same with any verse. "
                    + "Help › Try One Verse goes through it again.", nil)
        }
    }
}

extension AppModel {
    /// Help › Try One Verse, or the tip's Try one verse: from the start, in the reader.
    func startWalkthrough() {
        walkthrough = Walkthrough()
        showingToday = false
        if !bibleOnScreen { showBible() }
        column = .content
        advanceWalkthrough()
    }

    func endWalkthrough() { walkthrough = nil }

    /// A related passage looked at (PassagePeek).
    func walkthroughSawPeek() {
        guard var w = walkthrough, !w.peeked else { return }
        w.peeked = true
        walkthrough = w
        advanceWalkthrough()
    }

    func skipWalkthroughStep() {
        guard var w = walkthrough else { return }
        w.skip()
        walkthrough = w
    }

    /// Moves the walk on past what's been done: the reader's selection, the study's highlights and
    /// notes since it began, the commentary beside the text.
    func advanceWalkthrough() {
        guard var w = walkthrough else { return }
        var seen = Walkthrough.Seen(location: location, selected: selection?.start, commentaryOpen: besideOpen)
        let since = w.startedAt
        let place = w.place, verse = w.verse
        func onIt(_ book: String, _ chapter: Int, _ start: Int, _ end: Int) -> Bool {
            guard let place, let verse else { return true }
            return book == place.book && chapter == place.chapter && start <= verse && end >= verse
        }
        if w.step == .mark || w.step == .note || w.step == .respond || w.step == .practice {
            seen.marked = actions.liveMarks().contains { $0.resource == StudyBible.id && $0.updatedAt >= since && onIt($0.book, $0.chapter, $0.start, $0.end) }
            let notes = actions.fetch(Note.self).filter { $0.resource == StudyBible.id && $0.deletedAt == nil && $0.createdAt >= since
                && onIt($0.book, $0.chapter, $0.start, $0.end) }
            seen.noted = !notes.isEmpty
            let lines = notes.flatMap { actions.body($0).split(separator: "\n").compactMap(Questions.typedLine) }
            seen.responded = lines.contains { $0.purpose == .prayer }
            seen.practiceWritten = lines.contains { $0.purpose == .action }
        }
        let before = w
        w.advance(seen)
        if w != before { walkthrough = w }
    }
}
