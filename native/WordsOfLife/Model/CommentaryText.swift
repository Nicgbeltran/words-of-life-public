import Foundation

/// A commentary's note read in full in the study column ("Barnes in full", docs/redesign.md › The
/// study column): its lemma heads bold, its Scripture references links into the reader, and its
/// Greek linked to the word study (CommentGreek). A lemma head is the words of the verse a note
/// quotes before what it says on them ("And we know.", "All things.", "Work together for good."),
/// as Barnes, Henry and JFB print them. It's known by being the verse's own words in their order
/// (the KJV's, which those commentaries quote, or NASB95's), never by its look alone; and a head
/// the text runs on into starts a paragraph, as on the printed page. The source's words are never
/// changed: only made bold, linked, and broken into paragraphs at its heads.
enum CommentaryText {
    struct Paragraph: Equatable {
        var head: String
        var rest: String
    }

    /// The verses' words as a head may quote them: each text's words, lowercased, in order.
    struct Quoted: Equatable {
        let joined: String
        init(_ texts: [String]) {
            joined = " " + texts.map { CommentaryText.words($0).joined(separator: " ") }.joined(separator: " / ") + " "
        }
        var isEmpty: Bool { joined.trimmingCharacters(in: .whitespaces).isEmpty }
        /// These words, in this order, are in one of the verses' texts.
        func quotes(_ words: [String]) -> Bool { !words.isEmpty && joined.contains(" " + words.joined(separator: " ") + " ") }
    }

    /// Words a head has besides the verse's: JFB's "&c." ("And we know, &c.—").
    static let filler: Set<String> = ["c", "etc"]
    /// Words that don't make a head by themselves ("And so.", "To them.").
    static let small: Set<String> = ["and", "the", "for", "that", "who", "which", "are", "his", "him", "them", "they", "their",
                                     "but", "not", "with", "this", "these", "those", "you", "our", "unto", "was", "were", "shall"]

    /// A text's words: letters only, lowercased, apostrophes dropped ("God's" is "gods").
    static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "[’']", with: "", options: .regularExpression)
            .split { !$0.isLetter }.map(String.init)
    }

    /// "Verse 28.", "Verses 28, 29.", "Ver. 4.", "28." opening a note.
    private static let marker = try! NSRegularExpression(
        pattern: #"^\s*(?:(?:Verses?|Ver\.|V\.)\s*)?\d{1,3}(?:\s*(?:[-–,]|and|to)\s*\d{1,3})*\.\s*"#)
    /// Where a head's words stop: a full stop, a question or exclamation mark, a dash, a colon.
    private static let terminator = try! NSRegularExpression(pattern: #"\.(?=\s|—|–|$)|[?!](?=\s|$)|\s[-–—]\s|—|:\s"#)
    /// The end of a sentence before another starts.
    private static let boundary = try! NSRegularExpression(pattern: #"[.!?][”’"']?\s+(?=[A-Z“‘"'])"#)

    /// Whether a phrase is a head: a few words, capitalised, at least one of them more than a small
    /// word, that a verse has in this order.
    static func isHead(_ phrase: String, quoted: Quoted, mostWords: Int) -> Bool {
        let w = words(phrase).filter { !filler.contains($0) }
        guard !w.isEmpty, w.count <= mostWords, !phrase.contains(where: \.isNumber),
              phrase.first(where: \.isLetter)?.isUppercase == true,
              w.contains(where: { $0.count >= 3 && !small.contains($0) }) else { return false }
        return quoted.quotes(w)
    }

    /// The length (UTF-16) of the head opening `text`: a verse marker, then the verse's words with
    /// their full stop; 0 when there's neither.
    static func headLength(_ text: String, quoted: Quoted, mostWords: Int = 14, markers: Bool = true) -> Int {
        let ns = text as NSString
        var start = 0
        if markers, let m = marker.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
            start = m.range.location + m.range.length
        }
        let window = NSRange(location: start, length: min(160, ns.length - start))
        guard window.length > 0, !quoted.isEmpty,
              let t = terminator.firstMatch(in: text, options: .withoutAnchoringBounds, range: window) else { return start }
        let phrase = ns.substring(with: NSRange(location: start, length: t.range.location - start))
        guard isHead(phrase, quoted: quoted, mostWords: mostWords) else { return start }
        let mark = ns.substring(with: t.range)
        return [".", "?", "!"].contains(where: { mark.hasPrefix($0) }) ? t.range.location + 1 : t.range.location
    }

    /// A paragraph broken where its text runs on into a head ("…contribute to it. All things. All
    /// our afflictions…"): a sentence of a few of the verse's words, with no verse marker.
    static func split(_ text: String, quoted: Quoted) -> [String] {
        guard !quoted.isEmpty else { return [text] }
        let ns = text as NSString
        var pieces: [String] = [], from = 0
        // Not at the full stop of the note's own verse marker ("Verse 28. And we know.").
        let opening = marker.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)).map { $0.range.location + $0.range.length } ?? 0
        for m in boundary.matches(in: text, range: NSRange(location: 0, length: ns.length)) where m.range.location >= opening {
            let next = m.range.location + m.range.length
            let ahead = ns.substring(with: NSRange(location: next, length: min(200, ns.length - next)))
            guard headLength(ahead, quoted: quoted, mostWords: 8, markers: false) > 0 else { continue }
            let piece = ns.substring(with: NSRange(location: from, length: next - from)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty { pieces.append(piece) }
            from = next
        }
        let last = ns.substring(from: from).trimmingCharacters(in: .whitespacesAndNewlines)
        if !last.isEmpty { pieces.append(last) }
        return pieces
    }

    /// The note's paragraphs, each with its head (empty when it has none). Vincent's and
    /// Robertson's catchwords and MacArthur's headwords are their own (CommentGreek.catchword).
    static func paragraphs(_ text: String, source: String, quoted: Quoted) -> [Paragraph] {
        let study = CommentGreek.wordStudies.contains(source) || CommentGreek.headwords.contains(source)
        var out: [Paragraph] = []
        for part in text.components(separatedBy: "\n\n") {
            if study {
                if let c = CommentGreek.catchword(source, part) {
                    out.append(Paragraph(head: c.head, rest: CommentGreek.headwords.contains(source) ? " " + c.rest.dropFirst() : c.rest))
                } else {
                    out.append(Paragraph(head: "", rest: part))
                }
                continue
            }
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            for piece in split(trimmed, quoted: quoted) {
                let n = headLength(piece, quoted: quoted)
                let ns = piece as NSString
                out.append(Paragraph(head: ns.substring(to: n), rest: ns.substring(from: n)))
            }
        }
        return out
    }

    /// The note to read: its heads bold, its references links (`wol-passage:`, VaultText), and its
    /// Greek linked to the word study where the verses (`index`) or the lexicon have the word.
    static func attributed(_ text: String, source: String, quoted: Quoted, books: [(name: String, chapters: Int)],
                           index: [String: CommentGreek.Word]? = nil, lexicon: [String: CommentGreek.Word]? = nil) -> AttributedString {
        var out = AttributedString()
        for (n, p) in paragraphs(text, source: source, quoted: quoted).enumerated() {
            if n > 0 { out += AttributedString("\n\n") }
            out += run(p.head, bold: true, books: books, index: index, lexicon: lexicon)
            out += run(p.rest, bold: false, books: books, index: index, lexicon: lexicon)
        }
        return out
    }

    private static func run(_ text: String, bold: Bool, books: [(name: String, chapters: Int)],
                            index: [String: CommentGreek.Word]?, lexicon: [String: CommentGreek.Word]?) -> AttributedString {
        var out = AttributedString()
        guard !text.isEmpty else { return out }
        for piece in References.inText(text, books: books) {
            switch piece {
            case .passage(let label, let ref):
                var link = AttributedString(label)
                link.link = VaultText.passageURL(ref)
                if bold { link.inlinePresentationIntent = .stronglyEmphasized }
                out += link
            case .text(let words):
                for p in CommentGreek.pieces(words) {
                    var piece = AttributedString(p.text)
                    if bold { piece.inlinePresentationIntent = .stronglyEmphasized }
                    if p.greek, let found = index.flatMap({ CommentGreek.find($0, p.text) }) ?? lexicon.flatMap({ CommentGreek.findCited($0, p.text) }) {
                        piece.link = CommentGreek.url(found, as: p.text)
                    }
                    out += piece
                }
            }
        }
        return out
    }
}
