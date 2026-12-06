# 182. The sermon scroll has the drawing box's pens again, and a stroke freezes nothing (2026-11-03)

Status: In force. Area: Notes, ink and writing. Lane: docs/lanes/scroll-pens.md.
Amends N4's scroll head (docs/lanes/n4-*.md) and restores 138's pens on it.

The author, 2026-11-03, on 0.133.0: "it is still so slow and broken, I also hate the new pen bar, the one
for writing. Go back to the old one that was before all these tons of changes were made."

- **The pens over the page.** Pen in the scroll's head opens and closes one row floating over the page's
  top: Pen, Highlighter, Eraser, Lasso; the tool's colours and thicknesses; Draw with Finger. Undo and Redo
  are a pill at the top left. One setting with the box's (`drawingPaletteOpen`). The small row N4 put
  in the head goes. Page only folds the head to the name, Pen and Done.
- **What each does on a scroll.** The Pen is the one pen. The Highlighter is a marker stroke on writing and
  a real highlight on printed words. The Eraser takes whole strokes along its path, then highlights only
  when it touched no writing. The Lasso holds writing and moves or deletes it, recorded as a move
  (`replaces`, `byPiece`). The Pencil's double tap goes to the eraser and back.
- **Not back:** Question, Prayer and Action on a stroke, Dim, the Zoom Window, Paste, Add Photo, All tools,
  the eraser's Precise, the squeeze palette; the lasso takes no ink on printed words and has no resize.
  They need the box's page; each comes back if he asks. Add room isn't needed: the scroll grows.
- **A stroke freezes nothing** (docs/reliability/ipad-every-stroke-froze-2026-11-03.md): what notes name
  isn't read again for strokes; the scroll draws its stroke itself and lays out after a pause; the reader
  hears when the scroll leaves the front, so a Bible beside a scroll shows new leaves then. No archive
  snapshot off the Mac.

Proof: `SermonScrollTests`, `SermonScrollUITests`, the source check in `tests/test_sermon_scroll.py`, and a
copy of his study profiled on the iPad simulator. Would change: his word on what else he misses.
