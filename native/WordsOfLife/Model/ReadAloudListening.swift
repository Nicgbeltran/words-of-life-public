import Foundation

/// The window's half of read aloud (lane read-aloud): Listen on the Bible and on a book page, the
/// text for a chapter or page, the next one when a text ends, and following along. The page decides
/// what's heard (the author, 2026-11-29): the Bible on the page, in the voice on the device; the World
/// English Bible recording is offered in the bar only while the page shows the WEB. One Listen
/// behaviour ("Play right away"): it plays at once, and each head's Listen is lit only while its own
/// chapter or page is read.
extension AppModel {
    // MARK: Texts

    /// A chapter of the Bible the page shows (NASB95, or the switcher's Bible), as a text read aloud.
    func spokenChapter(_ book: String, _ number: Int) -> SpokenText? {
        guard let nasb = library.chapter(book, number) else { return nil }
        let page = pageChapter(nasb)
        let headings: [NasbHeading]
        if let other = otherBible(book, number) {
            headings = Self.extras(of: other, book: book).headings
        } else {
            headings = reference.nasb(book: book, chapter: number, hash: nasb.sha256)?.headings ?? []
        }
        let bible = pageBibleName(book, number)
        let chapters = books.first { $0.name == book }?.chapters
        var units = SpeechScript.chapter(book: book, chapter: number, verses: page.verses, headings: headings)
        if !units.isEmpty { units[0].text = SpeechScript.announcement(book: book, chapter: number, chapters: chapters) }
        guard units.count > 1 else { return nil }
        let title = (book == "Psalms" ? "Psalm" : book) + " \(number)"
        return SpokenText(place: .bible(bible: bible, book: book, chapter: number), title: title, from: bible, units: units)
    }

    /// The name of the Bible a chapter shows on the page ("NASB95", "ESV"…).
    func pageBibleName(_ book: String, _ number: Int) -> String {
        guard let other = otherBible(book, number) else { return StudyBible.id }
        return other.source.short.isEmpty ? other.source.name : other.source.short
    }

    /// A book, commentary, sermon or vault page as a text read aloud (all of it: Listen starts at the
    /// paragraph on screen, and a seek back reaches its top). The speech script runs off the main
    /// actor: a long sermon's page is dozens of passes over every paragraph.
    nonisolated static func spokenPage(_ page: Reading.Page) async -> SpokenText {
        let id = page.id, title = page.title, bookTitle = page.bookTitle, paragraphs = page.paragraphs
        let units = await Task.detached(priority: .userInitiated) { SpeechScript.page(title: title, paragraphs: paragraphs) }.value
        return SpokenText(place: .page(id), title: title.isEmpty ? bookTitle : title, from: bookTitle, units: units)
    }

    /// The text after (or before) one: the next chapter, on through the books; the book's next page.
    func spokenNeighbour(_ text: SpokenText, _ offset: Int) async -> SpokenText? {
        switch text.place {
        case .bible(_, let book, let chapter):
            guard let next = chapterBeside(book: book, chapter: chapter, offset: offset) else { return nil }
            return spokenChapter(next.book, next.chapter)
        case .page(let id):
            guard let page = shelf.page(id), let other = offset > 0 ? page.next : page.previous,
                  let next = shelf.page(other) else { return nil }
            return await Self.spokenPage(next)
        }
    }

    /// The chapter so many before or after, across books; nil before Genesis 1 or past Revelation 22.
    func chapterBeside(book: String, chapter: Int, offset: Int) -> Location? {
        guard let i = books.firstIndex(where: { $0.name == book }) else { return nil }
        var b = i, c = chapter + offset
        while c < 1 {
            b -= 1
            guard books.indices.contains(b) else { return nil }
            c += books[b].chapters
        }
        while c > books[b].chapters {
            c -= books[b].chapters
            b += 1
            guard books.indices.contains(b) else { return nil }
        }
        return Location(book: books[b].name, chapter: c)
    }

    // MARK: Listen

    /// The Bible's Listen is lit: the player open on this chapter of the Bible on the page (not
    /// another chapter, a book page or a sermon).
    var listeningToBible: Bool {
        let player = AudioPlayer.shared
        guard listening, player.sermonSource == nil, !player.readsPage else { return false }
        if let spoken = player.spoken { return spoken.place == .bible(bible: pageBibleName(location.book, location.chapter), book: location.book, chapter: location.chapter) }
        if let current = player.current { return current.book == location.book && current.chapter == location.chapter }
        return true
    }

    /// Whether Listen can show at all: the voice in the app, or the WEB recording.
    var canListen: Bool { AudioPlayer.shared.canReadAloud || AudioPlayer.shared.isAvailable }

    /// The Bible's Listen (its head, the Mac's ⋯, the chapter actions): lit, it closes the player;
    /// unlit, it reads this chapter now.
    func toggleBibleListening() {
        if listeningToBible { listening = false; return }
        listenToChapter()
    }

    /// Reads the chapter on the page aloud from a verse (else its start), at once; where the voice
    /// isn't in the build, plays the WEB recording as before. Returns what's wrong, if anything.
    @discardableResult
    func listenToChapter(_ book: String? = nil, _ number: Int? = nil, from verse: Int? = nil) -> String? {
        let player = AudioPlayer.shared
        let book = book ?? location.book, number = number ?? location.chapter
        if player.canReadAloud {
            guard let text = spokenChapter(book, number) else { return "There’s no text of \(book) \(number) to read aloud." }
            readAloudHere()
            if player.isReading(text.place), verse == nil {
                if !player.playing { player.play() }
            } else {
                startReadingAloud(text, from: verse.map { text.unit(atVerse: $0) } ?? 0)
            }
            listening = true
            return nil
        }
        if let wrong = player.request(book: book, chapter: number) { return wrong }
        listening = true
        return nil
    }

    /// Listen on a book page (the book's options menu): lit, it closes the player; unlit, it reads
    /// the page from the paragraph at its top, at once.
    func toggleBookListening(_ session: BookSession) {
        let player = AudioPlayer.shared
        let place = SpokenText.Place.page(session.pageID)
        if listening, player.isReading(place) { listening = false; return }
        if player.isReading(place) {
            if !player.playing { player.play() }
            listening = true
            return
        }
        guard player.canReadAloud, let page = session.page else { return }
        readAloudHere()
        let top = session.topParagraph
        listening = true
        Task {
            let text = await Self.spokenPage(page)
            guard session.pageID == page.id || session.page == nil else { return }
            self.startReadingAloud(text, from: text.unit(atParagraph: top))
        }
    }

    /// A text he asked to hear (Listen on a chapter or a book page, Listen from a verse) starts being read:
    /// the one start that counts as a use of read aloud (lane trial-counters), once the player has taken
    /// the text. Play after a pause, the next chapter read on by itself and the bar's Next never come here.
    func startReadingAloud(_ text: SpokenText, from unit: Int) {
        let player = AudioPlayer.shared
        player.readAloud(text, from: unit, play: true)
        guard player.isReading(text.place) else { return }
        FeatureUse.count(.readAloudStart)
    }

    /// This window gives the player its next texts and follows what's read.
    func readAloudHere() {
        let player = AudioPlayer.shared
        player.spokenNeighbour = { [weak self] text, offset in await self?.spokenNeighbour(text, offset) }
        player.onSpoken = { [weak self] text, unit in self?.followSpoken(text, unit) }
    }

    // MARK: Following along

    /// The reader keeps up with the sentence being read (the bar's follow toggle): the Bible turns to
    /// the chapter and brings the verse into view when it isn't (off screen, or on its last line); a
    /// book turns to the page and does the same with the paragraph. It judges by what the reader has on
    /// screen (this window's `spokenBibleScreen` and `spokenPageScreen`): once the verse it last brought into view has
    /// left the screen, he scrolled away, and it pauses until Go there. So do the Pencil on the page and
    /// his opening another chapter or page; it turns the page only for a new text. Not under the ink
    /// bar; a book followed this way never moves the Bible.
    func followSpoken(_ text: SpokenText, _ unit: SpeechUnit) {
        let player = AudioPlayer.shared
        guard player.follows, !player.followPaused else { return }
        // The Pencil on the page (the ink bar can be hidden while it writes): following pauses until
        // Go there, so the page never moves under a stroke.
        if PencilActivity.touched(since: player.followSince) {
            player.followPaused = true
            return
        }
        switch text.place {
        case .bible(_, let book, let chapter):
            guard tab == nil, !showingToday, !scriptureInk.active else { return }
            let place = Location(book: book, chapter: chapter)
            if location != place {
                // Following has placed this text already: he went elsewhere himself, so it pauses.
                if player.followPlaced { player.followPaused = true; return }
                location = place
            }
            player.followPlaced = true
            guard let verse = unit.verses?.lowerBound else { return }
            let screen = spokenBibleScreen.flatMap { $0.book == book && $0.chapter == chapter ? $0.verses : nil }
            guard let move = Self.follow(to: verse, last: player.followed, screen: screen) else { player.followPaused = true; return }
            if move {
                scrollBible(to: verse)
                spokenBibleScreen = nil  // measured again once the page has moved
            }
            player.followed = verse
        case .page(let id):
            guard !scriptureInk.active,
                  let session = openBooks.first(where: { $0.book == id.book && ($0.pinned == nil || $0.pinned == id) }) else { return }
            let paragraph = unit.paragraph ?? 1
            // Never leads the Bible (a book that follows both ways would otherwise move it).
            followLock = ("read-aloud", .now.addingTimeInterval(2))
            if session.pageID != id {
                if player.followPlaced { player.followPaused = true; return }
                session.go(to: id, paragraph: paragraph, following: true)
                player.followPlaced = true
                player.followed = paragraph
                spokenPageScreen = nil
                return
            }
            player.followPlaced = true
            let screen = spokenPageScreen.flatMap { $0.page == id ? $0.paragraphs : nil }
            guard let move = Self.follow(to: paragraph, last: player.followed, screen: screen) else { player.followPaused = true; return }
            if move {
                session.scrollParagraph = paragraph
                session.scrollToken += 1
                spokenPageScreen = nil  // measured again once the page has moved
            }
            player.followed = paragraph
        }
    }

    /// Following's one rule, by what's on screen: nil when the verse (or paragraph) it last brought into
    /// view has left the screen (he scrolled away: pause); else whether to bring this one into view (it's
    /// off screen or on the screen's last line). With nothing measured yet, it brings it into view.
    nonisolated static func follow(to target: Int, last: Int?, screen: ClosedRange<Int>?) -> Bool? {
        guard let screen else { return true }
        // The one it last placed (this one too, within a verse or paragraph of several sentences) has
        // left the screen: he scrolled away.
        if let last, !screen.contains(last) { return nil }
        let comfortable = screen.lowerBound...max(screen.lowerBound, screen.upperBound - 1)
        return !comfortable.contains(target)
    }

    /// The verse brought near the top without selecting it (Go to Verse's scroll; no Back entry).
    private func scrollBible(to verse: Int) {
        bibleScrollVerse = verse
        bibleScrollToken += 1
    }

    /// The bar's Go there: the reader to what's being read, and following again.
    func goToSpoken() {
        let player = AudioPlayer.shared
        guard let text = player.spoken, text.units.indices.contains(player.spokenUnit) else { return }
        player.followPaused = false
        player.followed = nil
        player.followPlaced = false
        player.followSince = .now  // a Pencil touch before Go there no longer pauses (only the last seconds')
        spokenBibleScreen = nil; spokenPageScreen = nil  // measured again where Go there lands
        let unit = text.units[player.spokenUnit]
        switch text.place {
        case .bible(_, let book, let chapter):
            jump(to: Location(book: book, chapter: chapter))
            if let verse = unit.verses?.lowerBound { scrollBible(to: verse); player.followed = verse }
        case .page(let id):
            openBook(id.book, page: id, paragraph: unit.paragraph)
            player.followed = unit.paragraph
        }
    }
}
