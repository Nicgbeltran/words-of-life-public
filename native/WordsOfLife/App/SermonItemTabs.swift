import Foundation

// Each sermon in a tab of its own (lane sermon-items, docs/lanes/sermon-items.md): opened from the
// Library like a book, as many side by side as he likes. The tab's session shows its source's page
// (vault:<collection> at the sermon's path, or Spurgeon's at its id), so the reader's tools, notes,
// highlights, ink and page writing work on it with the keys they always had.

extension AppModel {
    /// A sermon's session, pinned to its page, not following the Bible (it can't turn to follow).
    func sermonTabSession(_ page: Reading.PageID, place: ReadingPlace? = nil, lazy: Bool = false) -> BookSession {
        let kept = place ?? readingPlace(page.book)
        let paragraph = (kept != nil && kept!.key == page.key && kept!.number == page.number && kept!.paragraph > 1) ? kept!.paragraph : nil
        let session = BookSession(book: page.book, page: page, shelf: shelf, follow: .off, tab: SermonItems.id(page), pinned: page, lazy: lazy, paragraph: paragraph)
        // Turning past its end opens the neighbour, but never takes a Finished one up again by itself.
        session.openElsewhere = { [weak self] other in self?.openSermonTab(other, reopens: false) }
        return session
    }

    /// Opens one sermon in its own tab: in the reader (`placement`), or behind the Library (`background`,
    /// the Library's Open in New Tab), its tab already open brought forward.
    /// `block`: the sermon's paragraph (as stored) to open at, a search's or a citing row's.
    func openSermonTab(_ page: Reading.PageID, placement: BookPlacement = .reader, background: Bool = false, reopens: Bool = true,
                       block: Int? = nil) {
        guard let shown = shelf.page(page) else {
            problem = "That sermon isn’t on this device yet."
            return
        }
        closeWordStudyPopup()
        let tab = SermonItems.id(page)
        if session(tab: tab) == nil { openBooks.append(sermonTabSession(page)) }
        if let block, let paragraph = shown.paragraphs.firstIndex(where: { ($0.block ?? -1) >= block }) {
            session(tab: tab)?.go(to: page, paragraph: paragraph + 1, jump: true)
        }
        let kept = readingPlace(page.book)
        let onIt = kept.map { $0.key == page.key && $0.number == page.number } ?? false
        if background {
            if !tiles.contains(tab) { tiles.open(tab, in: tiles.tile(holding: Tiles.Tab.library)?.id, front: false, before: Tiles.Tab.library) }
            message = "Opened in a new tab: \(sermonTitle(page))"
        } else {
            switch placement {
            case .reader:
                tiles.open(tab)
                showingToday = false
            case .newTile:
                let readingTile = currentBook.flatMap { tiles.tile(holding: $0.tabID)?.id } ?? tiles.readingTile
                tiles.openInNewTile(tab, beside: readingTile, edge: .right)
            case .beside:
                if !bibleOpen { showBible() }
                let bibleTile = tiles.tile(holding: currentBibleTab.id)?.id ?? tiles.tiles.first { $0.tabs.contains(where: Tiles.Tab.isBible) }?.id
                tiles.openInNewTile(tab, beside: bibleTile ?? tiles.readingTile, edge: .right)
            }
            column = .content
            showingPhoneTabs = false
        }
        saveTabs()
        // Where he is in the source: on this sermon (the Library's Reading), his paragraph in it kept.
        if !onIt { rememberPlace(of: page.book, page: page, paragraph: 1, force: true) }
        // Opened on purpose (the Library, Undo Close Tab, a tab moved): a sermon marked Finished is taken
        // up again, as a book is; turned to from a neighbour's end, it stays Finished.
        if reopens, actions.isFinished(tab) {
            do { try actions.setSermonFinished(tab, page: page, title: sermonTitle(page), finished: false) } catch { report(error); return }
            changed()
        }
    }

    /// The sermon's title as its tab shows it: its own, without the feed's tail.
    func sermonTitle(_ page: Reading.PageID) -> String {
        guard let raw = shelf.pageTitle(page) else { return Sermons.sourceName(page.book) }
        return page.book.kind == .sermons ? raw : SermonItems.tidy(raw).title
    }

    /// Marks one sermon Finished, or takes it up again; Finished takes it off Up next.
    func finishSermon(_ page: Reading.PageID, finished: Bool = true) {
        let id = SermonItems.id(page)
        do {
            guard try actions.setSermonFinished(id, page: page, title: sermonTitle(page), finished: finished) else { return }
            if finished { try actions.removeFromUpNext(id, copies: []) }
        } catch { report(error); return }
        changed()
        message = (finished ? "Finished: " : "Taken up again: ") + sermonTitle(page)
    }
}

extension AppModel {
    /// A sermon source's reader book, by its name in the From list.
    func sermonSourceBook(_ source: String) -> Reading.BookID? {
        if source == SermonItems.spurgeon { return ReadingShelf.spurgeon }
        if source == SermonIndex.name { return SermonIndex.book }
        return shelf.books(.vault).first { $0.group == "Sermons in your vault" && ReadingShelf.splitAuthor($0.id.id, fallback: "").0 == source }?.id
    }

    /// An older Up next entry on a whole sermon source (before each sermon was its own) taken off.
    func removeSourceFromUpNext(_ book: Reading.BookID) {
        do { try actions.removeFromUpNext(book.resource, copies: []) } catch { report(error); return }
        changed()
    }
}

extension AppModel {
    /// The sermon a reading place in a sermon source is on (a vault sermon collection's, Spurgeon's);
    /// nil for a book's place.
    func placeSermon(_ place: ReadingPlace) -> Reading.PageID? {
        guard let id = Reading.BookID(resource: place.uid) else { return nil }
        switch id.kind {
        case .sermons: return Reading.PageID(book: id, key: id.id, number: place.number)
        case .vault where shelf.info(id)?.group == "Sermons in your vault": return Reading.PageID(book: id, key: place.key, number: 1)
        default: return nil
        }
    }

    /// Where he left off (the sidebar, Today, the Library): a book where he was in it, or the sermon he
    /// was on in its own tab, never a whole sermon collection.
    func continueReading(_ place: ReadingPlace, placement: BookPlacement = .reader) {
        if let page = placeSermon(place) { openSermonTab(page, placement: placement) }
        else if let id = Reading.BookID(resource: place.uid) { openBook(id, placement: placement) }
    }

    /// A reading place's name and where in it, as the lists of what he's reading show it: a sermon by
    /// its own title, from its source.
    func placeTitles(_ place: ReadingPlace) -> (title: String, detail: String)? {
        guard let id = Reading.BookID(resource: place.uid), let info = shelf.info(id) else { return nil }
        if let page = placeSermon(place) {
            return (sermonTitle(page), page.book.kind == .sermons ? Sermons.sourceName(page.book) : info.title)
        }
        return (info.title, place.title)
    }
}
