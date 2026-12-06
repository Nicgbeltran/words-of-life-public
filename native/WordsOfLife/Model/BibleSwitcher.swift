import Foundation

/// The Bible on the page (docs/native-plan.md decision 66; the author chose "C", 2026-10-07): NASB95,
/// the study text, or any translation the library holds (ESV, BSB, KJV…) as the page's only text,
/// with another under each verse if he likes (ReaderOptions.parallel, NASB95 among them then).
///
/// Every note, highlight and underline stays anchored to NASB95's exact words, as before. Reading
/// another Bible, they show by verse: a highlighted verse is tinted (the whole verse, in the mark's
/// own style), a verse with notes has its pen. Words selected there are marked on the whole NASB95
/// verse(s) they're in, and a new note begins with the words selected, quoted with their Bible's
/// name. Nothing of the other Bible goes into the study, its sync or its exports: its text is read
/// from library.sqlite3 for the page only. Ink on the words, being placed on NASB95's letters,
/// shows on NASB95 only.
extension AppModel {
    /// The translation chosen for the page; nil for NASB95.
    var chosenBible: OpenLibrary.Source? {
        let id = readerOptions.bible
        guard !id.isEmpty, id != Self.studyBible else { return nil }
        return openLibrary.readingChoices().first { $0.id == id }
    }

    /// The other Bible's chapter the page shows now; nil when the page is NASB95 (none chosen, or a
    /// chapter that Bible hasn't: the JPS's Old Testament only). Whatever a book has selected: a book
    /// holding the selection (`surface`) once turned the page back to NASB95, so Open in New Tab › BSB
    /// read and named NASB95 (lane BOOK, W1-85).
    var shownBible: OpenLibrary.BibleChapter? {
        guard let chapter else { return nil }
        return otherBible(chapter.book, chapter.chapter)
    }

    /// Whether the page shows another Bible than NASB95 now.
    var showsOtherBible: Bool { shownBible != nil }

    /// A chapter of the chosen Bible (kept for the chapter shown, so the views' many reads are one query).
    func otherBible(_ book: String, _ number: Int) -> OpenLibrary.BibleChapter? {
        let id = readerOptions.bible
        guard !id.isEmpty, id != Self.studyBible else { return nil }
        let key = "\(id)|\(book)|\(number)"
        if let kept = otherBibleKept, kept.key == key { return kept.chapter }
        let found = openLibrary.bibleChapter(book: book, chapter: number, source: id)
        otherBibleKept = (key, found)
        return found
    }

    /// The text the page lays out: the chosen Bible's verses (at NASB95's numbers), or NASB95's own.
    func pageChapter(_ nasb: Library.Chapter) -> Library.Chapter {
        guard let other = otherBible(nasb.book, nasb.chapter) else { return nasb }
        return Self.page(of: other, book: nasb.book, chapter: nasb.chapter)
    }

    nonisolated static let studyBible = StudyBible.id

    /// A translation's chapter as the reader lays out a chapter: its verses in order. Its hash names
    /// the Bible, never NASB95's, so nothing anchors to it.
    nonisolated static func page(of other: OpenLibrary.BibleChapter, book: String, chapter: Int) -> Library.Chapter {
        Library.Chapter(book: book, chapter: chapter, sha256: "bible:\(other.source.id)",
                        verses: other.verses.keys.sorted().map { Library.Verse(number: $0, text: other.verses[$0] ?? "", missing: false) })
    }

    /// The other Bible's headings and footnotes, in the form NASB's own come in, so the page sets
    /// them alike: each heading line before its verse (Psalm titles, Psalm 119's stanzas and the
    /// Psalter's books as NASB's are), each footnote a letter after its verse's words.
    nonisolated static func extras(of other: OpenLibrary.BibleChapter, book: String) -> NasbChapter {
        var extras = NasbChapter()
        var letter = 0
        for verse in other.verses.keys.sorted() {
            // The Bible's own numbers where they differ (the Vulgate's Psalm 22 read as Psalm 23).
            if let own = other.own[verse] { extras.headings.append(NasbHeading(verse: verse, at: 0, kind: .title, text: own)) }
            for (i, line) in (other.headings[verse] ?? []).enumerated() {
                let kind: NasbHeading.Kind
                if line.range(of: #"^Book (One|Two|Three|Four|Five)$"#, options: .regularExpression) != nil {
                    kind = .book
                } else if book == "Psalms", stanzas.contains(line) {
                    kind = .stanza  // Psalm 119's letters
                } else if book == "Psalms", verse == 1, i > 0, !(other.headings[verse] ?? [])[..<i].allSatisfy({ $0.hasPrefix("Book ") }) {
                    kind = .title  // a psalm's title, under its heading
                } else {
                    kind = .section
                }
                extras.headings.append(NasbHeading(verse: verse, at: 0, kind: kind, text: line))
            }
            let words = (other.verses[verse] ?? "") as NSString
            let notes = (other.notes[verse] ?? []).map { text -> NasbNote in
                defer { letter += 1 }
                return NasbNote(offset: words.length, letter: footnoteLetter(letter), text: text)
            }
            if !notes.isEmpty { extras.verses[verse] = NasbVerse(notes: notes) }
        }
        return extras
    }

    /// a…z, then aa, ab… as printed Bibles letter their notes.
    nonisolated static func footnoteLetter(_ n: Int) -> String {
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        return n < 26 ? String(letters[n]) : String(letters[n / 26 - 1]) + String(letters[n % 26])
    }

    nonisolated static let stanzas: Set<String> = ["Aleph", "Beth", "Gimel", "Daleth", "He", "Waw", "Vav", "Zayin", "Heth", "Teth",
                                                    "Yodh", "Kaph", "Lamedh", "Mem", "Nun", "Samekh", "Ayin", "Pe", "Tsadhe", "Qoph",
                                                    "Resh", "Sin and Shin", "Shin", "Taw", "Tav"]

    /// Words selected on another Bible's page, marked on NASB95: its whole verses, the selection's
    /// first to last (those NASB95 has; ESV's 3 John 15 is in NASB95's verse 14).
    func wholeVerseAnchor(_ s: Selection) -> Anchor? {
        guard let chapter else { return nil }
        let numbers = chapter.verses.filter { !$0.missing }.map(\.number)
        guard let first = numbers.first(where: { $0 >= s.start }) ?? numbers.last,
              let last = numbers.last(where: { $0 <= s.end }) ?? numbers.first, last >= first else { return nil }
        return try? StudyActions.anchor(in: chapter, start: first, end: last)
    }

    /// The other Bible's selected words and their reference ("John 3:16 ESV").
    func otherWords(_ s: Selection) -> (words: String, reference: String)? {
        guard let other = shownBible, let chapter else { return nil }
        let numbers = other.verses.keys.sorted().filter { $0 >= s.start && $0 <= s.end }
        guard let first = numbers.first, let last = numbers.last else { return nil }
        let pieces = numbers.map { n -> String in
            let text = other.verses[n] ?? ""
            return text.utf16Slice(n == first ? (s.startOffset ?? 0) : 0, n == last ? s.endOffset : nil)
        }
        let words = pieces.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return nil }
        let reference = "\(chapter.book) \(chapter.chapter):\(first)" + (last != first ? "–\(last)" : "") + " \(other.source.short)"
        return (words, reference)
    }

    /// The other Bible's selected words as Copy and a new note give them: the words, then the reference.
    func otherQuoted(_ s: Selection) -> String? {
        otherWords(s).map { $0.words + "\n" + $0.reference }
    }

    /// The page in another Bible, or NASB95 again ("" or "NASB95"), from the reader's menu or Claude.
    /// The Bible tab in front takes it as its own (decision 116); `quiet` when a tab chosen brings
    /// its Bible back, which says nothing.
    func readBible(_ id: String, quiet: Bool = false) {
        let wanted = id == Self.studyBible ? "" : id
        guard readerOptions.bible != wanted else { return }
        var options = readerOptions
        options.bible = wanted
        // The same Bible under each verse would only repeat it; NASB95 under NASB95 likewise.
        if options.parallel == wanted || (wanted.isEmpty && options.parallel == Self.studyBible) { options.parallel = "" }
        readerOptions = options
        if quiet { return }
        if wanted.isEmpty {
            message = "\(StudyBible.id) on the page"
        } else if let source = openLibrary.readingChoices().first(where: { $0.id == wanted }) {
            // A Bible without this chapter leaves NASB95 on the page: the toast says so (lane Data honest).
            message = chapter.map { openLibrary.bible(wanted, has: $0.book) } == false
                ? BibleCoverage.missing(source.short, book: location.book, part: openLibrary.coverage(source))
                : "\(source.short) on the page. Your notes and highlights show by verse; marking puts them on \(StudyBible.id)’s verses"
        }
    }

    /// A page label for the reader's head: "NASB95", "ESV", "ESV · with NASB95".
    var pageBibleName: String {
        let main = shownBible?.source.short ?? Self.studyBible
        guard let chapter, let under = besideText(chapter.book, chapter.chapter) else { return main }
        return "\(main) · with \(under.short)"
    }

    // MARK: Stepping through the Bibles (⌥⌘← and ⌥⌘→, as Logos's parallel resource sets)

    /// The Bibles the page steps through: NASB95, then each the library holds that has this
    /// chapter, in the library's order (the JPS isn't offered in Romans).
    func bibleCycle() -> [String] {
        guard let chapter else { return [Self.studyBible] }
        let has = openLibrary.biblesWithChapter(book: chapter.book, chapter: chapter.chapter)
        return [Self.studyBible] + openLibrary.readingChoices().map(\.id).filter { has.contains($0) }
    }

    /// The page in the next Bible (`step` 1) or the one before (-1) that has this chapter, keeping
    /// the verse at the top and the verses selected; after the last, NASB95 again. The Bible's page
    /// only: a book in the reader is left alone.
    func stepBible(_ step: Int) {
        guard surface == nil, let chapter else { return }
        let cycle = bibleCycle()
        guard cycle.count > 1 else {
            message = "No other Bible in your library has \(chapter.book) \(chapter.chapter)"
            return
        }
        let current = readerOptions.bible.isEmpty ? Self.studyBible : readerOptions.bible
        let index = cycle.firstIndex(of: current) ?? 0
        let position = ((index + step) % cycle.count + cycle.count) % cycle.count
        let top = readerTopSpot
        let kept = selection
        readBible(cycle[position])
        // The same verses, whole: words chosen in one Bible's wording mean nothing in another's.
        if let kept { selection = Selection(start: kept.start, end: kept.end) }
        // The verse that was at the top stays there (its start: the other wording's lines differ).
        if let top {
            bibleSpot = ReadingSpot(verse: top.verse, offset: 0)
            bibleSpotToken += 1
        }
        let name = position == 0 ? Self.studyBible : (openLibrary.readingChoices().first { $0.id == cycle[position] }?.short ?? cycle[position])
        message = "\(name) on the page · \(position + 1) of \(cycle.count) Bibles with \(chapter.book) \(chapter.chapter) · ⌥⌘← ⌥⌘→"
    }
}
