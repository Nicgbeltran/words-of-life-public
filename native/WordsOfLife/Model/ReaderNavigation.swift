import CoreGraphics
import Foundation

/// The reader's way on (lane reader-nav, decisions 3a and 4a): the head's chapter title, the card
/// at a chapter's end, the scrolling reader's keys and a finger's target near a verse number. Pure
/// rules, so the head, the card and the text views (ReaderView, ChapterEndCard, ChapterText)
/// decide alike on the Mac, the iPad and the iPhone, and the tests read them without a window.
enum ReaderNavigation {
    typealias Location = AppModel.Location

    /// The head's name for a chapter: "Psalm 23" (one psalm), else "Romans 8". The book keeps its
    /// name, "Psalms", everywhere else (the picker, references, the sidebar).
    static func chapterTitle(_ book: String, _ chapter: Int) -> String {
        "\(book == "Psalms" ? "Psalm" : book) \(chapter)"
    }

    /// A place's name on a face (Back's, Forward's, the history list): "Psalm 23:1" for a psalm. Its
    /// accessibility label keeps "Psalms 23:1", which the tests and VoiceOver's references use.
    static func face(_ label: String) -> String {
        label.hasPrefix("Psalms ") ? "Psalm " + label.dropFirst("Psalms ".count) : label
    }

    // MARK: The card at a chapter's end (W1-75)

    /// What the card at a chapter's end offers: the next chapter, and when the chapter is one of
    /// today's plan readings, Mark Read and the next reading.
    struct EndCard: Equatable {
        var next: Location?
        var plan: PlanStep?
        /// Nothing to offer (the Bible's last chapter, no plan): no card.
        var shows: Bool { next != nil || plan != nil }
    }

    struct PlanStep: Equatable {
        /// This chapter is marked read today.
        var read: Bool
        /// Today's next reading not yet read, after this one, and the plan it's in.
        var nextReading: Location?
        var nextPlan: String?
    }

    /// `readings`: today's plan readings (and those still to catch up) with their plan's name, in
    /// the Today page's order.
    static func endCard(here: Location, next: Location?, readings: [(plan: String, portion: Daily.Portion)],
                        readToday: (Location) -> Bool) -> EndCard {
        func isHere(_ p: Daily.Portion) -> Bool { p.book == here.book && p.chapter == here.chapter }
        guard readings.contains(where: { isHere($0.portion) }) else { return EndCard(next: next, plan: nil) }
        let after = readings.first { !$0.portion.read && !isHere($0.portion) }
        return EndCard(next: next, plan: PlanStep(read: readToday(here),
                                                  nextReading: after.map { Location(book: $0.portion.book, chapter: $0.portion.chapter) },
                                                  nextPlan: after?.plan))
    }

    /// "Next: Romans 9" (never "Next chapter: …", the head's arrows' name, which the UI tests find).
    static func nextLabel(_ next: Location) -> String { "Next: " + chapterTitle(next.book, next.chapter) }

    /// "Next in M'Cheyne: John 4".
    static func readingLabel(_ plan: PlanStep) -> String {
        guard let reading = plan.nextReading else { return "" }
        return "Next in \(plan.nextPlan ?? "Your Plan"): " + chapterTitle(reading.book, reading.chapter)
    }

    // MARK: Keys in the scrolling reader (decision 4a)

    /// A plain key the reader hears (the caller maps only unmodified keys, and Shift-Space).
    enum Key { case left, right, space, shiftSpace }
    enum KeyAction: Equatable {
        /// The chapter before (-1) or after (1).
        case chapter(Int)
        /// A screen down (1) or up (-1).
        case page(Int)
    }

    /// ← → turn chapters and Space pages down (⇧Space up) in the scrolling reader, while no text
    /// field has the keyboard and no word card is open (its ← → step words). The paged reader keeps
    /// its own page keys, and a book's page (no chapter to turn) is left as it was.
    static func keyAction(_ key: Key, paged: Bool, typing: Bool, cardOpen: Bool, turnsChapters: Bool) -> KeyAction? {
        guard !paged, !typing, !cardOpen, turnsChapters else { return nil }
        switch key {
        case .left: return .chapter(-1)
        case .right: return .chapter(1)
        case .space: return .page(1)
        case .shiftSpace: return .page(-1)
        }
    }

    // MARK: A finger's target (W1-79)

    /// Apple's least touch target.
    static let fingerSide: CGFloat = 44

    /// The target (a verse number, a footnote letter) whose glyph, grown to a `side`-point square
    /// around its centre, holds the point; the nearest when two do.
    static func nearTarget<T>(_ point: CGPoint, among candidates: [(rect: CGRect, target: T)], side: CGFloat = fingerSide) -> T? {
        var best: (distance: CGFloat, target: T)?
        for candidate in candidates {
            let r = candidate.rect
            let grown = r.insetBy(dx: -max(0, (side - r.width) / 2), dy: -max(0, (side - r.height) / 2))
            guard grown.contains(point) else { continue }
            let distance = hypot(point.x - r.midX, point.y - r.midY)
            if best == nil || distance < best!.distance { best = (distance, candidate.target) }
        }
        return best?.target
    }
}

extension PhoneTab {
    /// Whether the iPhone's bottom bar shrinks while scrolling down: never (lane iphone-tabs-dock,
    /// the author 2026-11-28: "I always want all the buttons all the time"; amends decisions 117 and 152).
    static func minimizes(_ tab: PhoneTab) -> Bool { false }
}
