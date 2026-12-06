import Foundation

/// Where the commentary goes in the reader, from the room the reader has rather than the size
/// class: the iPad's chapter column is "compact" in portrait while it's 560 points wide, so the
/// commentary used to vanish there instead of finding another place (Codex's iPad review,
/// 2026-10-06). Beside the text when both fit, else below it; on every device.
enum ReaderLayout {
    /// The narrowest the chapter's text is let get beside the commentary (about 40 letters a line
    /// at the usual size).
    static let textMin = 380.0
    /// The narrowest a commentary column is let get.
    static let columnMin = 260.0
    /// What the text keeps below the commentary, and the least the commentary takes there.
    static let textMinHeight = 220.0, belowMinHeight = 160.0
    /// The usual share of the reader's height the commentary takes below the text.
    static let belowShare = 0.45

    /// The commentary sits beside the text in a reader this wide (else below it).
    static func beside(readerWidth: Double) -> Bool { readerWidth - textMin >= columnMin }

    /// The commentary's width beside the text: what was chosen (or its usual width for one or two
    /// columns), never leaving the text less than `textMin`.
    static func besideWidth(chosen: Double, columns: Int, readerWidth: Double) -> Double {
        let wanted = chosen > 0 ? chosen : (columns > 1 ? 620 : 350)
        return max(columnMin, min(wanted, readerWidth - textMin))
    }

    /// The commentary's height below the text: its share of the reader's, within limits.
    static func belowHeight(share: Double, readerHeight: Double) -> Double {
        let wanted = readerHeight * (share > 0 ? share : belowShare)
        return max(belowMinHeight, min(wanted, readerHeight - textMinHeight))
    }

    /// A tapped word's panel at the top of the column beside the text (decision 108): its usual
    /// share of the column's height, the least and most, and never shorter than its head and a line
    /// of the sentence.
    static let wordUsual = 0.55, wordLeast = 0.18, wordMost = 0.8, wordFloor = 120.0

    /// The word's panel's height in a column this tall (as the reader offers it).
    static func wordHeight(share: Double, column: Double) -> Double {
        let share = share > 0 ? min(max(share, wordLeast), wordMost) : wordUsual
        return min(max(share * column, wordFloor), max(wordFloor, column * wordMost))
    }

    /// The share a panel dragged to this height keeps.
    static func wordShare(height: Double, column: Double) -> Double {
        guard column > 0 else { return 0 }
        return min(max(height / column, wordLeast), wordMost)
    }

    /// Whether two commentaries fit side by side in this width; if not, they take turns (tabs).
    static func sideBySide(_ columns: Int, width: Double) -> Bool { columns > 1 && width >= 2 * columnMin }

    // MARK: The tabs beside the text, sized by shares (docs/lanes/beside-tabs.md)
    //
    // Every size the column remembers is a share of the room it's offered (the reader's width beside
    // the text, its height below it, the column's width between two tabs), never points: the same
    // share fits a window as it's resized or turned, a Split View, or another device's screen, and
    // nothing is worked out from the size anything drew (decision 11).

    /// The column beside the text or below it: below where the reader hasn't room for both,
    /// wherever "The Bible and One Below" put it, or on the iPad held upright (`upright`). The author,
    /// 2026-10-19: "Put the commentary below the text on the iPad in portrait, as before tiles":
    /// the Bible's tile (70% of the window, decision 118) has room for both by width there, but the
    /// text beside the column came to about 340 points; before tiles the reader was 560 and it went
    /// below.
    static func below(readerWidth: Double, chosen: Bool, upright: Bool = false) -> Bool {
        chosen || upright || !beside(readerWidth: readerWidth)
    }

    /// A saved share as it may be used: 0 (or nil) for the usual, else within 0.05…0.95.
    static func cleanShare(_ share: Double) -> Double? {
        guard share.isFinite, share > 0 else { return nil }
        return min(0.95, max(0.05, share))
    }

    /// The column's width beside the text for a share of the reader's width (none: a width dragged
    /// before shares, else the usual for one or two showing), never leaving the text less than
    /// `textMin` nor the column less than `columnMin`.
    static func besideWidth(share: Double, legacyWidth: Double = 0, columns: Int, readerWidth: Double) -> Double {
        let wanted = cleanShare(share).map { $0 * readerWidth } ?? (legacyWidth > 0 ? legacyWidth : (columns > 1 ? 620 : 350))
        return max(columnMin, min(wanted, readerWidth - textMin))
    }

    /// The share a column dragged to `width` keeps (within what `besideWidth` allows there).
    static func besideShare(width: Double, readerWidth: Double) -> Double {
        let reader = max(1, readerWidth)
        return max(columnMin, min(width, reader - textMin)) / reader
    }

    /// The narrowest either of two tabs side by side is let get, and the gap the divider between them takes.
    static let paneMin = 220.0
    static let splitGap = 9.0

    /// The first of two tabs' width side by side in a column `width` wide, for its share (0: half).
    static func splitWidth(share: Double, width: Double) -> Double {
        let room = max(0, width - splitGap)
        let wanted = room * (cleanShare(share) ?? 0.5)
        guard room >= 2 * paneMin else { return (room / 2).rounded() }
        return min(max(wanted, paneMin), room - paneMin).rounded()
    }

    /// The share a divider dropped `x` points into the column gives the first tab.
    static func splitShare(x: Double, width: Double) -> Double {
        let room = max(1, width - splitGap)
        return splitWidth(share: max(0.05, min(0.95, x / room)), width: width) / room
    }

    /// A divider dragged nearly to the edge closes the column (Logos's mobile split): beside the text,
    /// a column dragged under 60% of its least width; below it, under 60% of its least height.
    static func closesBeside(draggedWidth: Double) -> Bool { draggedWidth < columnMin * 0.6 }
    static func closesBelow(draggedHeight: Double) -> Bool { draggedHeight < belowMinHeight * 0.6 }

    // MARK: The Mac's three columns with something beside the chapter

    /// On the Mac the notes column took every point the window had beyond the chapter's usual 620,
    /// so at 1440 and 1900 points wide the commentary (and his handwriting, and a sermon's outline)
    /// fell below the text: 620 is under `textMin + columnMin`. With something beside the text, the
    /// chapter's column asks for the text and a column of its usual width (350) first, and the
    /// notes stop at `notesMaxBeside`, which keeps a comfortable writing width (about 75 letters).
    static let macSidebar = 220.0, macNotesMin = 300.0, notesMaxBeside = 560.0
    /// The chapter's column with something beside the text: its usual width.
    static let macBesideIdeal = 840.0

    /// The least the chapter's column takes with something beside the text: the text at its
    /// narrowest and a column at its usual width, as far as the window spares it beyond the sidebar
    /// and the notes' least (in a narrower window the column goes below the text, as before).
    static func macReaderMin(windowWidth: Double, columns: Int = 1) -> Double {
        max(380, min(textMin + (columns > 1 ? 2 * columnMin : 350) + 1, windowWidth - macSidebar - macNotesMin - 2))
    }

    /// Two tabs showing beside the text: the chapter's column asks for the text and two at their
    /// usual width (620), so in a window that has it they stand side by side rather than taking turns
    /// (at 1600 points one tab's 840 left the two 460, under `2 × columnMin`).
    static func macBesideIdeal(columns: Int) -> Double { columns > 1 ? textMin + 620 + 100 : macBesideIdeal }
}
