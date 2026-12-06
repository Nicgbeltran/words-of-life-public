# 201. Fifteen old findings fixed: where the Word tab goes, a tile's width kept, one tap for the Bible map (2026-11-09)

Status: In force. Area: Look, layout and first use. Amends 120 (where the Word tab opens). Touches 118 and 149 (a tile's width), 130 (its rule
is the one the Word tab now follows), 154 (the Bible map, Ready for Sunday's rows), 178 (the margin's glosses), 184 and 186 (ending a sermon)
and 194 (the Library's search row).
Lane old-findings (docs/lanes/old-findings.md). Shipped in 0.156.3 (204). Tests: TilesTests, TilesModelTests, BesideTabsTests, NoteAttachmentsTests,
ClaudeOpsNoteAttachmentsTests, SermonNotebookTests, DailyTests, KeyWordGlossTests, OriginalSearchTests; WordStudyUITests, LibraryTabUITests,
DailyPlainUITests, ReaderNavUITests, PrayerWUEditorUITests; the lane's source guards in tests/test_native_source.py (docs/code-map.md names each).

The author, 2026-11-09: "Start the recheck". The list's audit had folded 26 findings from the Oct 19–Nov 5 walks and crawls into one task. Four
checkers traced each through main: fifteen were still in the code, each small. A sixteenth, the Bible map's squares, was shown by the lane's own
test. Nothing is added but what makes an existing control work or say why it can't.

Tiles and tabs:

- **The Word tab opens where it shows.** Show in a Tab follows decision 130's rule ("open it in any right tab if there is one. If not, just make
  a little pop-up window"). In order: in front, where it is open and its tile is drawn; a tile of its own under the commentary's, or at the
  Bible's right (below the Bible only on the iPad held upright), where that tile would show and fold no other; a tab in the tile already beside
  the Bible; else no tab, and the card stays with Show in a Tab off and its reason under it. It never goes below the Bible on the Mac or in
  landscape, and never in front of a sermon's tab. Before, in a narrow window the new tile folded the Bible, the word and Notes into one strip,
  the Word tab behind.
- **A word tapped while the Word tab doesn't show gets its card**: its tile folded away for room, behind Hide Other Tiles, or behind a sermon's
  writing. The reader asks the same question Show in a Tab does (`wordTabShows`).
- **A starting point is fitted to the room.** Its shares are a guess for a wide window, not sizes he chose, so "Bible, Commentary and Notes"
  shows three tiles in the Mac's default window. A saved layout keeps its own shares.
- **A tile gets its width back** from Undo Close Tab and from ⌥⌘C off and on, but only when nothing moved: the tab was all its tile held, the
  same tiles stand in the same splits, no line was dragged since, and the new tile stands where the old one did. Otherwise it shares its
  neighbour's room, as before. The sizes are fitted to the room there is now. Undo Close Tab's are in memory. ⌥⌘C's are this window's own, under
  `readingTabs.columnRoom` beside its saved tabs, never inside `Tiles` (layouts sync and export those). A commentary opened another way
  forgets the width kept for it.
- **Each saved layout's row and each pen set's row in Ready for Sunday has a ⋯ menu** with the commands that were only under a long press. Its
  label names the row ("Layout <name> actions", "Pen set <name> actions"), never "More". The long press and right-click stay.
- **The Library page folds its search row by the room it is given**, on any device: under 540 points the field stands with one Options menu, as
  on the iPhone. Before, the wide row was cut off at the left of a narrow tile.

Word study:

- **A person's or place's dictionary chip, and each related chip, opens one page.** They are buttons on the page's own path. Several links in
  one list row opened every dictionary at once on the iPad.
- **A word study's "In this verse" label isn't link-coloured**; it was never a link.
- **Greek search**: clearing the field brings the Try examples back, the placeholder is the first of them ("G25 aorist in John", a search that
  finds something), and the same search asked again opens afresh.

Sermons:

- **A note already in a sermon can't be attached to that sermon.** Its row stays in the chooser, dimmed, "Already in this sermon"; the note's own
  Attach to sermon is off with the reason. The refusal sits only where a new row would be made, so a row saved before is reused or restored as
  it was. Claude's `attach` op says so in a dry run and skips, not stops, when an earlier op in the same file put the note there. Rows the old
  fault saved stay; nothing draws them.
- **Ending a sermon takes off the translation its Compare put under each verse**, and says so ("… ESV is no longer under each verse"), by End
  sermon or the scroll's Done. It turns off only what Compare turned on and is still there: Under each verse as he set it himself, or changed
  it to since, stays. Remembered in the window, in memory.

Reader, Today and prayer:

- **A link between two verses of one chapter is listed once**, from the end it was made from. With nothing selected the link sheet says "Select
  the verses to link first." and Save link is off.
- **A commentary's gloss in the margin opens the Commentary tab on that commentary.** It sets the chosen commentary, the same as choosing it
  there.
- **The side chapter map's back-on-top arrow is a 44-point-tall target**, but only as wide as its own column, so the stops beside it keep
  their taps (`chapterMap.toTop`).
- **Prayer**: Add to today’s session shows "“<name>” is in today’s Pray for." on a person's card and in a request's detail. Use this card
  version is off, with its reason, when there is one saved version and nothing differs.
- **The Bible map takes one tap and works the square out.** Its 1,189 squares were buttons 10 points apart that took each other's taps: Micah
  6's square opened Micah 7. The squares are no longer buttons; each keeps a VoiceOver label and action, and the identifier
  `bibleMap.<Book>.<chapter>`. A tap in a gap counts for the square before it.

Left as they are:

- Tapping an old sermon's handwriting still reads it. Whether it should write is the author's to decide (the route, if yes, is in the pitch's Review).
- The Library's "Not started" for Bibles and pages is the author's to decide.
- End sermon doesn't put back a translation he had under each verse before Compare replaced it. One he turned off and on again by hand, to the
  same translation, is still taken off.

Not seen when it shipped: a real iPad and iPhone, and the Mac app by hand. The proof is the tests and an iPad simulator only. ReaderNavUITests,
DailyPlainUITests and PrayerWUEditorUITests aren't in the release gate; they are run by hand.

What would change it: the Word tab landing in a tile he didn't mean it for, a width that comes back wrong, or a finger on the real iPad's Bible
map opening a neighbour's chapter.
