# 101. The Pencil on the Bible writes as the drawing box does (2026-10-16).

Status: In force; amended by 133 (the ink bar offers Pen, Brush and Pencil: no fountain pen). Area: Notes, ink and writing.

The author: "it is pretty hard to use the apple pen the same way it is used in a drawing on the bible itself." Of four guesses he picked three: lines changing after he lifts (underlines and rings redrawn as ruled lines and ovals), a thin, flat, laggy line, and none of the box's pens. Now (docs/lanes/lane6-pencil-like-box.md):
- The ink bar offers the box's Fountain, Ballpoint, Brush and Pencil with the box's own colour and thickness presets (`BiblePen`, `DrawingTools.load()`); the choice is kept on this device (`bibleInkPen` in the view settings). Icons only, as in the box, and the bar wraps to two rows where one doesn't fit (`ViewThatFits`, each row its own `AnyView`).
- Strokes are written by the box's `PenInk` (pressure from Apple Pencil's force, stabilization, the brush's swell) with predicted touches drawn ahead of the tip, and drawn by `StrokeArt`, sizes in the box's units against 18-point text so ink scales with the type. `InkStroke` keeps `tool` and `dash` (optional; older ink is the even line it was).
- An underline or a loop is still anchored to its words but drawn exactly as written while its words stay on one line beside it (`InkKinds.fitsAsDrawn`); only a reflow that breaks them over lines draws it by rule, in its own pen. (Superseded by decision 106: nothing is recognised or drawn by rule now.)
- Each mark is one `CALayer` sized to its strokes; the go being written draws over the visible part of the chapter only.
