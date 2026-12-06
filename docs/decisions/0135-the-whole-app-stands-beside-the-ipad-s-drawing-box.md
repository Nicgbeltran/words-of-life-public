# 135. The whole app stands beside the iPad's drawing box (2026-10-24)

Status: In force; amended by 245 (2026-12-05: a leaf's page is its own tab in a tile beside the Bible on the Mac and iPad; the pane beside the app, and the Mac's sheet, are for a page that is no leaf: a note with no passage, a Memory or prayer page). Area: Look, layout and first use. Lane: docs/lanes/s1-sermon-whole-app.md.
Amends 41 (the iPad's drawing box at every size: its `ChapterOver` is now the iPhone's only).

The author, writing sermon notes on the iPad, 2026-10-23: "remove ALL restrictions there seems to be
when a sermon is open. Make it like a normal tab", with "Word study does NOT work when sermon is
open", "Can't open side bar when sermon is open!", "Why can't I search bible when sermon is open?"
and "x is not working on the bottom left".

- **The app, not a bare reader.** On the iPad the drawing box no longer replaces the window:
  `RootView` always shows `DrawingBeside { AppColumns() }`, the sidebar and the tiles (every tab)
  on the left of the divider and `DrawingSheet` on the right, the divider's share, snap, double-tap
  and first-time label as before. Search, word studies, the Library, commentaries, Every work,
  cross-reference tabs, the sidebar and every tile's × work while writing. The app is one view
  whether the box is open or not, and the box one view whatever its width: neither is built again
  when the box opens, the divider moves, Page only changes or the window narrows.
- **Page only and a narrow window.** With the box's Page only
  (`writingFocus`, lane S2) or under 752 points, the box takes the whole width and the app stays
  built under it; Show Bible slides the app itself in over the box with what it had in front, and
  Back to writing (or a tap beside it) puts it away.
- **One box, one note.** Nothing on the left can put another request in the box's place
  (`editDrawing`, Write on page, the editor's Draw refuse while a box is open; a source guard holds
  every `drawing = DrawingRequest(`), nor close, trash or reload the note it writes into (`trash`,
  `open`, the editor's ×). The Notes tab shows only "Writing on … in the drawing box. The column
  comes back when it's closed.": no second editor of that note, and none of its pages (live beside
  the box they hung the app; docs/reliability/). `canReplaceEditor` still refuses another note; its alert says "Save
  and close or cancel the drawing box first".
- **Where things go beside the box.** When a box opens and the Notes tab took the front, the Bible
  comes forward. The commentary's tile goes below the Bible (the left pane is upright) and back at
  its right when the box closes, as on a turn. The sermon's passage pill stands over the Bible's
  page in its tile. A cross reference opens as a tab beside the Bible, a preview while the app is
  out of sight under the box.
- **A selection reported inside the text view's update waits a turn.** The hang the lane's tests
  found (docs/reliability/a-selection-set-inside-the-text-views-update-lane-s1-2026-10-24.md): the
  iPad's chapter text view's selection, reported inside its own `update`, is set on the next turn,
  and only if nothing newer set the selection meanwhile.

Retired: `DrawingReaderPage` and `ChapterOver` on the iPad, `columnInReader` (the column's tabs in
the bare reader, whose grey × did nothing with only "Your handwriting" open). The Mac's box is a
sheet, unchanged.

Proven by `WholeAppBesideBoxUITests` (failed on main first: no sidebar beside the box; nothing
slid in over the narrow box), `SermonCaptureUITests`, `MemoryDrawingUITests`, `EveryWorkUITests`,
`ThreePaneUITests`, `WordCardUITests`, `NoteLayerUITests`, and the source guards
`test_a_drawing_box_opens_only_when_none_is_open`,
`test_the_notes_tab_beside_the_drawing_box_is_only_its_line` and
`test_a_selection_reported_inside_the_text_views_update_waits_a_turn`. What would change it: the
Notes tab's pages proven safe beside the box (then they can come back there), or a way to read two
notes at once while writing.
