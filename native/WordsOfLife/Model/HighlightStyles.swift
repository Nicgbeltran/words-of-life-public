import Foundation

private final class StylesBundleToken {}

/// The web app's 70 highlight styles (shared/highlight-styles.json): an id, a label, a group,
/// the effects that draw it, an optional study symbol and its usual colour.
struct HighlightStyle: Decodable, Hashable, Identifiable {
    var id: String
    var label: String
    var group: String
    var effects: [String]
    var symbol: String
    var color: String

    static let all: [HighlightStyle] = {
        guard let url = Bundle(for: StylesBundleToken.self).url(forResource: "highlight-styles", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([HighlightStyle].self, from: data)) ?? []
    }()

    static func named(_ id: String) -> HighlightStyle? { all.first { $0.id == id } }

    /// "Key word" (lane my-key-word, W2-09): the word he says a verse turns on, one word of one verse
    /// in the Bible; its Greek or Hebrew is the verse's margin gloss in place of the library's key word.
    static let keyWord = "keyword"

    /// The palette's search (src/HighlightPicker.tsx): styles whose name holds the words.
    static func matching(_ query: String) -> [HighlightStyle] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? [] : all.filter { $0.label.lowercased().contains(q) }
    }

    /// Whether one of your saved styles matches: its name, palette, colour or style's name.
    static func matches(_ preset: StylePreset, _ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return !q.isEmpty && "\(preset.name) \(preset.palette) \(preset.color) \(named(preset.style)?.label ?? preset.style)".lowercased().contains(q)
    }

    static var groups: [(name: String, styles: [HighlightStyle])] {
        var order: [String] = []
        for s in all where !order.contains(s.group) { order.append(s.group) }
        return order.map { g in (g, all.filter { $0.group == g }) }
    }
}

// MARK: How the page draws each style (lane ni-fixes, W1-16)

/// What the reader really draws for a style. The page draws a highlight with text attributes only,
/// which keep every offset exact and never move a line (contracts 78, 108), so a box, brackets, a
/// margin mark, pointers, a line of its own, an outline, capitals or a study symbol can't be drawn
/// as named there yet. Rather than promise them, the Styles menu, My styles and the style finder
/// name each such style with what it shows as (the iPad crawls of 2026-10-21 found nine shown as a
/// plain highlight and the 41 study symbols with no symbol). One table, read by the renderer
/// (ChapterLayout.apply), the swatches and the menus, so they can't disagree.
extension HighlightStyle {
    enum Look: String, CaseIterable, Sendable {
        case highlight, solid, coloredWords, underline, thinUnderline, doubleUnderline, thickDoubleUnderline
        case dashDotUnderline, dottedUnderline, strike, bold, italic, larger, smallCaps, shadow, glow, fire

        /// In words, after "shows as".
        var words: String {
            switch self {
            case .highlight: "a highlight"
            case .solid: "a solid background"
            case .coloredWords: "coloured words"
            case .underline: "an underline"
            case .thinUnderline: "a thin underline"
            case .doubleUnderline: "a double underline"
            case .thickDoubleUnderline: "a thick double underline"
            case .dashDotUnderline: "a dash-dot underline"
            case .dottedUnderline: "a dotted underline"
            case .strike: "a line through"
            case .bold: "bold coloured words"
            case .italic: "italic coloured words"
            case .larger: "larger words"
            // The reading faces' small capitals come and go (Charter has none), so the words take
            // the colour too: something always shows (the crawl saw nothing on the verse).
            case .smallCaps: "coloured words, in small capitals where the typeface has them"
            case .shadow: "a shadow"
            case .glow: "a glow"
            case .fire: "orange words with a glow"
            }
        }
    }

    /// How the page draws one effect (an effect it doesn't know: a highlight).
    static func look(ofEffect effect: String) -> Look {
        switch effect {
        case "solid", "block": .solid
        case "text": .coloredWords
        case "underline": .underline
        case "pencil": .thinUnderline
        case "double-underline": .doubleUnderline
        case "triple-underline": .thickDoubleUnderline
        case "wavy": .dashDotUnderline
        case "dotted": .dottedUnderline
        case "strike": .strike
        case "bold": .bold
        case "italic": .italic
        case "large": .larger
        case "all-caps", "small-caps": .smallCaps
        case "shadow": .shadow
        case "glow": .glow
        case "fire": .fire
        default: .highlight  // fill, and box, color-box, double-box, brackets, margin-bar, margin-pointer, pointers, outline
        }
    }

    /// The effects the page draws as their names say.
    static let drawnAsNamed: Set<String> = ["fill", "solid", "text", "underline", "double-underline", "dotted", "strike", "bold",
                                            "italic", "large", "shadow", "glow", "fire"]

    var looks: [Look] { (effects.isEmpty ? ["fill"] : effects).map(Self.look(ofEffect:)) }

    /// True when the page draws what the name says: every effect drawn as named, and no symbol
    /// (the page draws none).
    var shownAsNamed: Bool { symbol.isEmpty && effects.allSatisfy(Self.drawnAsNamed.contains) }

    /// Its name in the Styles menu, My styles and the finder: the name alone when the page draws
    /// it so, else the name and what it shows as ("Box — shows as a highlight").
    var menuTitle: String {
        shownAsNamed ? label : "\(label) — shows as \(looks.map(\.words).joined(separator: " and "))"
    }
}
