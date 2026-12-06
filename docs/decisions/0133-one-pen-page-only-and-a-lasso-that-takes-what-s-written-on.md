# 133. One pen, Page only, and a lasso that takes what's written on the verse boxes (2026-10-24)

Status: In force; amended by 138 (Page only folds the head to a slim line; the floating column went into the pens over the page). Area: Notes, ink and writing. Lane: docs/lanes/s2-writing-room.md (step 1).
Shipped in 0.105.0. Amends 79 (the pens: the fountain pen goes), 101 and 105 (the Bible's Pen
offers the box's pens: now Pen, Brush, Pencil), 109 and 127 (a passage's verse boxes: the lasso
takes what's written on them).

The author, 2026-10-23, after writing a sermon's notes on the iPad: "Remove fountain pen entirely and
just have ball pen as my only pen, I hate fountain"; "Make the actual white board space larger and
allow all else to be hidden"; "The lasso must take all not just the verses, it did it but super
slowly."

- **One pen.** The ball pen's even line is the pen everywhere: the drawing box's toolbar and
  squeeze palette, the sermon tools and dock, the Mac's box, and Pen on the Bible and on books
  (Mac, iPad, iPhone). It is called Pen ("Pen (an even line)" in the box's toolbar). The brush pen
  and the pencil stay. A saved choice of the fountain pen (the box's tool and the one before it,
  the Bible's ink bar) reads as the pen; nothing chooses the fountain pen again (`DrawingTools.offered`,
  `BiblePen.offered`). Its case stays so what was saved with it decodes, its presets stay in pen
  sets and exports, and strokes already written with it are drawn exactly as they were.
- **More page.** The typed words are folded each time the box opens (his were kept open: about 85
  points of the page at every sermon); the foot's hint shows only until the Pencil has written.
- **Page only.** One button at the trailing end of the box's head folds the head, tabs, toolbar,
  foot and sermon dock away; the page fills the box (S1's DrawingBeside gives the box the whole
  window on the iPad). The dock's own column floats over the page's right edge, with Page only lit
  (to come back) and Done (Save and close) pinned under it. Kept per device (`writingFocus`, the
  windows' store). The canvas keeps its place, so writing not yet saved survives the switch.
- **The lasso takes what's written on what it takes.** Strokes mostly inside the loop, as before,
  and every stroke a quarter of which lies on a text box the lasso takes (its frame grown by half a
  line) or most of which lies in those boxes' rows (one and a half lines above and below each,
  across the page): a verse box's underlines, loops, brackets and the words written beside it go
  with it, every letter. One rule in the
  model (`DrawingSelection.onBoxes`, `taken`) for the iPad and the Mac.
- **And quickly, and safely.** During a move the text boxes follow by a transform instead of being
  drawn again at every step; the put-down sets the page once instead of twice. A recovery copy or a
  save made mid-drag reads the page as it was at the lift (it missed the lifted strokes before);
  an Undo, a tool change or a paste mid-drag puts the drag back first (an Undo mid-drag could
  crash or bring strokes back). Measured on the iPad simulator: see the verification record.
