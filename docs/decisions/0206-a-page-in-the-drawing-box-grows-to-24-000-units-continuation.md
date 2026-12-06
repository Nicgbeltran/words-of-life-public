# 206. A page in the drawing box grows to 24,000 units; continuations still join at 6,000 (2026-11-22)

Status: In force. Area: Notes, ink and writing. Extends 140 (sermon pages three times the size), 192 (full-page
writing) and the leaf's pages (167). Lane tall-pages (docs/lanes/tall-pages.md). Tests: named in docs/code-map.md.

The author, 2026-11-21: "how big can these sermon notes get before it lags to add more verses and writings? I want ti
to be able toh handle A TON", and, asked whether to raise the page's height limit or carry on on new pages, he
chose to raise it. One page of his was already at the old 6,000 and the rest at 4,200 to 5,400.

- **Any page in the box grows to 24,000 units** (`DrawingFormat.maxHeight`): Add room above and below, writing near
  the foot, a lasso move, a paste, verses added at the foot. Width stays 6,000.
- **6,000 keeps its other jobs** (`DrawingFormat.oldMaxHeight`): where a continuation joins its parent
  (`LeafContinuation.limit`; a continuation stores only a parent pointer, so the number is applied when the page is
  shown); the height a page that never grew reads at, however far its ink's outline pokes past its foot; rooms and
  margin ink on the Bible and book pages (an older build re-encodes a whole room clamped to 6,000 at any stroke);
  and how tall a page starts. A page passes 6,000 only when he grows it.
- **Overflow from the reader splits at a page's reach**: 6,000 for a page that never grew, its own height for a
  grown page that has a continuation, 24,000 for a grown page that has none (stored 24,000 tall in the same save).
  A continuation is laid out at `max(6,000, its parent's height)`.
- **The box grows a page only when its lowest ink has moved down or has a point below the foot**, and gives room at
  open only where that is safe; Add Room Below is off on a page that has a continuation.
- **A picture PencilKit draws is at most 8,000 pixels a side and 24 megapixels** (the lasso's lifted picture, a
  room's ink): past the largest texture PencilKit aborts the app.
- **Not changed:** 10,000 strokes, 400,000 points and 200 text boxes a page; the retired browser UI keeps 6,000.

**What it costs, measured** (docs/reliability/a-page-four-times-as-long-2026-11-22.md): a full 24,000 page pauses
0.29 to 0.49 s at each save in the simulator against about 0.1 s for a full page before; the Mac's box repaints it
in 19 ms. The save that reads only what changed is the lane that would take the pause away.

**What an older build does with a grown page:** it hides the page and its continuations and refuses to open it; it
deletes and rewrites nothing. The iPhone is on 0.156.5 until it is updated. A `Drawing` record that isn't a leaf,
grown past 6,000, makes an older Mac build refuse the whole export, and its daily backup then makes none: check for
one before rolling the Mac back past this build.

**What would change it:** the Mac's whole-page canvas or the save's pause becoming what he feels first; a page
that needs more than 10,000 strokes.
