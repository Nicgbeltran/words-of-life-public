# 119. Every feature is a tab: the pages that were sheets open as tabs (2026-10-19)

Status: In force; amended by 245 (2026-12-05: a leaf he writes on is one more tab, `page:leaf/<uid>`). Area: Look, layout and first use. Lane: docs/lanes/every-tab.md (E0–E2). Shipped
in 0.92.0. The column beside the text (E3a, E3b) and Notes' research tabs (E4, after the notes
rewrite) are to come.

The author, 2026-10-19, on 0.91.1: "2 notes is now just a tab that can be opened and moved like ALL of
the features of the app". Then: "Go: build Every tab E0 → E1 → E2 → E3a → E3b now with your picks for
choices 2–6; E4 after the notes rewrite."

**One list of page kinds** (`Model/TabPages.swift`, `TabPage`): Search, Clippings, Drafts from
Claude, Sermons I heard, Trash, Ready for Sunday, Ask my notes, the Obsidian vault and one vault
document, a word, person, place or event, every Library page (a topic, an article, a confession, the
Topic Guide, the topic studies and one study, maps, pictures, hymns, the lexicon, the harmony…), a
work's About page and a scanned book. Each is a tab in the tiles (decision 118) on the Mac and the
iPad: opened as before (the sidebar, the menus, ⌘F, a link, Claude's `open` op), moved, kept in
layouts and brought back after a relaunch. Its id is `page:<kind>/<part>…`, percent-escaped, so it
reads back whole on another device; one this app doesn't know (a newer app's, synced in a layout) is
kept and shown as a tab that says it needs a newer Words of Life, never dropped. A window holds one
Search, Clippings, Drafts, Sermons I heard, Trash, Ready for Sunday, Ask my notes, vault, Topic Guide
and topic studies list (opening another turns the one open); a scanned book's tab is turned to the
page asked for. The iPhone shows one page at a time (decision 117), so there they stay the sheets
they were.

**In a tab** a page has no Done (its × closes it) and no least size (its tile gives the size). The
Greek and Hebrew search is Search's second scope in the same tab. A page that leads to others (a
Library page, a word, a vault document, an About page) keeps a stack of its own, with Back above it
on the Mac (no toolbar row there, decision 118).

**Choices 2–6 (the pitch's, Claude's picks).** A Library page picked in the Library takes the
Library's place, as a work does; ⌘-click or Open in New Tab keeps the Library and opens it beside. A
page opened from another page (a topic from an article, a word from a topic) stays in that page's
tab, with Back. The strip's + opens the Library; its right-click (touch and hold on the iPad) lists
every kind to open. A word beside the text becoming a Word tab, and the iPhone's commentary below the
text, are E3's.

**Nothing typed is lost by a tab.** Page tabs aren't kept built (decision 118's "kept built" is for
the Bible, Notes, Today, Prayer and Memory): what's typed in one is kept as it's typed, Clippings'
comments as before, a topic study's title and introduction and a new study begun in the Topic Guide
in recovery files per window and tab (`Model/StudyDrafts.swift`), read back when the page is built
again and removed once saved. A save over a field another window or device has changed since the
words were begun is refused, field by field, and both are offered (`updateStudy`'s
`expectedTitle`/`expectedIntroduction`), never written over unseen. Closing a page's tab never saves.

Tests: TilesTests `testEveryPagesTabReadsBackFromItsId`; TilesModelTests
`testEveryPageThatWasASheetOpensAsATab`, `testPagesTabsComeBackAfterARelaunchAndInALayout`,
`testATabFromANewerAppIsKeptNamedAndClosedAlone`,
`testALibraryPageTurnsTheLibraryIntoItAndAPageFromAPageStaysInItsTab`,
`testATopicStudySaveOverANewerVersionIsRefused`, `testStudyDraftsAreKeptPerEditorUntilSaved`;
LibraryTabTests `testALibraryPageOpensAsItsOwnTab`; ClaudeOpsTests (the `open` op's new views); the
release gate's UI tests closing page tabs; source guard
`test_every_page_that_was_a_sheet_is_a_tab_on_the_mac_and_the_ipad`.

What would change it: a page he wants over the window again (a sheet that must be answered before
anything else, as Drafts' Edit then accept still is), or the iPhone gaining tiles.
