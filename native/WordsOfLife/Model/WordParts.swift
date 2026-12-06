import Foundation

/// What a Greek word is built from, in plain words (lane word-parts): read into wordstudy.sqlite3 by
/// server/word_parts.py from Abbott-Smith's derivations, in up to two steps ("ἐκτενής fervent ←
/// ἐκτείνω to stretch out", "ἀ- not + ὑποκρίνομαι to pretend"), and, for a word checked by hand
/// (shared/word-parts-checked.json), whether its parts still carry what it means. Nothing about a
/// word's parts is worked out on the device.
struct WordParts: Equatable {
    struct Part: Hashable {
        var text: String
        /// The part's own entry, opened when it's tapped; nil for ἀ- ("not") and a word outside the lexicon.
        var strong: String?
        var gloss: String
    }

    enum Verdict: String {
        /// The word's use still carries what its parts say.
        case fit
        /// The parts only help remember the word: its use isn't what they say.
        case aid

        var label: String {
            switch self {
            case .fit: "Parts fit"
            case .aid: "Memory aid only"
            }
        }
    }

    /// Each step: one word it comes from, or its parts; a second step says where a one-word step's word
    /// comes from in turn.
    var steps: [[Part]]
    var verdict: Verdict?
    var reason = ""
    var source = ""

    /// The Word study page's caution about parts applies: parts are shown, not checked as fitting.
    var cautions: Bool { verdict != .fit }

    /// The row's help and the page's caution, in one wording.
    static let caution = "A word’s parts help you remember it; its use, not its parts, tells what it means."

    /// The row read aloud: "ἀ- not, plus ὑποκρίνομαι to pretend".
    var spoken: String {
        steps.map { step in step.map { "\($0.text) \($0.gloss)" }.joined(separator: ", plus ") }
            .joined(separator: "; from ")
    }
}
