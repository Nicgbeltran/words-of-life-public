# 138. The drawing box's head folds to one line, the foot goes, and the pens float over the page (2026-10-24)

Status: In force; amended by 245 (2026-12-05: in a leaf's tab Page only folds the head and floats the pens but doesn't take the window; Hide Other Tiles does). Area: Notes, ink and writing. Lane: docs/lanes/s2-writing-room.md (step 3).
Shipped in 0.108.0. Amends 133 (Page only: the head folds to a slim line instead of going, and
its floating column retires), 136 (Done: a sermon's page has it in its head now), 93 (no foot on
any page) and 57/the redesign's sermon dock (it retires into the pens over the page).

The author, 2026-10-24 21:30, after 0.106.0 on the iPad: "when I'm opening a sermon, there's still
way too much stuff on the top, on the bottom, and on the right side. The top and the bottom: make
them like drop-downs so that I can open and close them ... I really want maximum whiteboard space.
For the right side, the toolbar: make it so it's kind of like a toolbar that can be open and closed
... how Goodnotes does it ... you just click a button to open or close it."

- **The head folds (Page only).** Page only, a chevron at the head's end, folds the head to one
  slim line: the sermon's (or verse's) name, where the ink is, Show Bible where the chapter can't
  stand beside, Pen, Done and Page only lit. The passage row, the tabs and their panel, the typed
  words and the toolbar's rows fold away, and on the iPad the box takes the whole window (S1's
  DrawingBeside, the same `writingFocus` key). One control, the same name both ways, kept per
  device. Step 1's floating column of tools retires: the pens and the slim line have its parts.
- **No foot.** Done is in the head on every page (a note's already was, decision 93); Add room is
  in the pens and the full toolbar; the zoom is a pill on the page; the foot's hint went.
- **The pens over the page.** Wherever the toolbar's rows aren't shown (a sermon's page with Simple
  Sermon Tools, or Page only), Pen in the head opens and closes one row floating over the page's
  top edge: Pen, Highlighter, Eraser, Lasso; Question, Prayer, Action; the colours (or the eraser's
  choices) and thicknesses; Add room, Dim, the Zoom Window, Paste, All tools (which leaves Page
  only too). Undo and Redo are a small pill at the page's top left. Closed, the page has the box's
  whole width and the pen in hand stays in hand. Open or closed is kept per device
  (`drawingPaletteOpen`), open at first. The iPad's sermon dock beside the page and the sermon
  toolbar's row retire into it; the Lasso joins Simple Sermon Tools (the verse boxes, decision 133).
- **Never moves ink.** The page keeps its place in the box (its canvas is never made again); the
  pens and the pill float over it, so nothing measures them; the rows are chosen by the width the
  box is given. The ink's bounds are the same open and folded (WritingRoomUITests).
