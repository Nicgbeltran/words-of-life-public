import Foundation

/// Prayer words read with their Markdown. Imported Ebenezer pages and words copied from Logos
/// bring **bold** days, *italics*, [links](…), Obsidian [[wikilinks]] and "- " lists: inline
/// Markdown is read (line breaks kept, so numbered lines stay as written), a wikilink to a
/// chapter becomes a passage link and any other its label, a "- " line reads "•", and every
/// reference is a link (PassageLinks). The saved words never change; editors show them as typed.
enum PrayerWords {
    static func attributed(_ text: String, books: [(name: String, chapters: Int)]) -> AttributedString {
        let bulleted = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            guard let item = line.wholeMatch(of: #/(\s*)[-*+]\s+(.*)/#) else { return String(line) }
            return item.1 + "• " + item.2
        }.joined(separator: "\n")
        let markdown = VaultText.markdown(bulleted) { link in VaultText.passage(link, books: books).map(VaultText.passageURL) }
        let parsed = (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        return PassageLinks.linking(parsed, books: books, options: .lists)
    }

    /// The first `count` characters of read words, for a long card before Read full words.
    static func opening(_ words: AttributedString, count: Int) -> AttributedString {
        guard words.characters.count > count else { return words }
        let end = words.characters.index(words.startIndex, offsetBy: count)
        return AttributedString(words[words.startIndex..<end]) + AttributedString("…")
    }
}
