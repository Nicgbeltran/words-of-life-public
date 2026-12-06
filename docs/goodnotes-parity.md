# GoodNotes parity: writing in the drawing box

The author asked (2026-10-06) for every feature GoodNotes has for writing, so the drawing box gives him
"full range to write well". This is the list, from GoodNotes' own guides (the Goodnotes User Guide on
goodnotes-team.notion.site: Pen, Pencil, Highlighter, Eraser, Tape, Shapes, Lasso, Text, Laser
Pointer, Ruler, Zoom Window, Pen Gestures, Edit notes, Search and Handwriting Recognition, Configure
Goodnotes; and support.goodnotes.com's Text Tool, Improved User Interface and Select, move and edit
content articles), with where each stands here. Update it as features land.

Status: **have** (in the app), **0.55** (this release), **next** (planned, in order), **not doing**
(and why).

## Text boxes (Text tool) — 0.55, reworked to the measured app (native-plan decision 46)

Since decision 46: a tapped box has left/right pills only (width, re-wrap); scaling and turning are the
lasso's Resize; paste lands at the pressed point running to the page's edge, Modern 24 pt; the second
tap types where tapped; size is a slider in points; Textbox Style has presets and Advanced (round
corner, border width, padding). The table below is from 0.55.

| GoodNotes | Here |
|---|---|
| Text tool: tap the page, type | 0.55 (a drag sets the box's width) |
| Goes back to the lasso after one box; Pin Text Tool keeps it | 0.55 |
| Tap a box to choose it (any tool, with a finger); tap again to type; double-tap to type | 0.55 |
| Drag to move; tap outside to finish | 0.55 |
| White corner squares scale; blue circles resize (re-wrap); round handle turns | 0.55 (top and bottom circles set a least height) |
| Option resizes from the centre (keyboard) | 0.55 on the Mac |
| Object Menu: Color, Text Size, Font, Format, Align & Spacing, List Type, Textbox Style; Cut, Duplicate, Delete, More | 0.55 |
| More: Delete, Save as Default, Textbox Style, Edit Text, Align and Spacing, Format, Duplicate, Copy, Cut, Front, Back, Lock | 0.55 (and List) |
| Fonts: Modern, Classic, Technical | 0.55 (Helvetica Neue, Palatino, Menlo) |
| Bold, italic, underline, strikethrough; ⌘B ⌘I ⌘U while typing | 0.55, for the whole box |
| Formatting a selected range of words | not doing yet: a box has one style (the format would need styled runs in Swift, Python and the browser) |
| Highlight (text background) | not doing: Textbox Style's fill covers a box; per-word highlight needs styled runs |
| Align left, centre, right, justify; line spacing | 0.55 |
| Bullets and numbers | 0.55 (every paragraph a list item; "1. " typed at the start isn't turned into a list) |
| Textbox Style: fill, outline, shadow | 0.55 |
| Save as Default (Object Menu and the Text tool's bar, lit when it differs) | 0.55 |
| Paste text onto the page | 0.52 (toolbar Paste, ⌘V, a finger held on the page) |
| Lock / Unlock; Front / Back | 0.55 (Front draws the box over the ink) |
| Goodnotes AI, Writing Tools, Image Playground, Link | not doing (not writing) |
| Full-page text | not doing: a text box as wide as the page does the same here |

## Pens — have (native-plan decision 79)

Tap the pen in hand again for its settings, as in GoodNotes; tap a chosen thickness again for its
line style.

| GoodNotes | Here |
|---|---|
| Fountain pen (pressure), ball pen (even) | have |
| Brush pen (highly pressure sensitive) | have: a hairline at a touch to 1.7 times its size pressed; on the Mac (and a finger) fuller as it slows, tapering as it lifts |
| Pencil (texture, shading by pressure and tilt) | have: PencilKit's pencil on the iPad (its grain, darker pressed, broad tilted); grainy see-through graphite in pictures, exports, the Mac and the web |
| Colour slots: add, change, move, remove, restore; presets, history, custom wheel, hex, eyedropper | have |
| Thickness presets and slider | have |
| Solid, dashed or dotted line | have (per thickness preset of the fountain, ball and brush pens) |
| Pressure sensitivity, tip sharpness, tip flatness | have pressure sensitivity (fountain and brush; Min still follows pressure a little); tip sharpness and flatness not doing: PencilKit draws its own tips |
| Stroke stabilization | have (the pens and the highlighter; the line trails the pen) |
| Draw and hold for shapes | have (in every pen's settings too) |
| Highlighter: draw in straight line | have |
| Spellcheck handwriting | not doing yet (needs handwriting recognition by word; see search below) |

## Eraser — have, plus next

| GoodNotes | Here |
|---|---|
| Precise / standard / stroke eraser | have (precise and stroke) |
| Erase highlighter only (pens only) | have |
| Erase tape only | have (2026-10-08: the filter's Tape Only; tape and shapes go whole; native-plan decision 76) |
| Clear page | have |
| Auto-deselect (back to the last tool after erasing) | have (2026-10-08: on the eraser's bar, off to start, kept on the device; native-plan decision 75) |

## Lasso — have, plus next

| GoodNotes | Here |
|---|---|
| Freehand or rectangle; move, resize, turn, recolour, cut, copy, duplicate, delete, paste | have |
| Object Menu appears at once after lassoing | 0.55 |
| Included in Selection (handwriting, highlighter, text…) | have (2026-10-08): Handwriting, Highlighter, Text Boxes, named on the lasso's bar ("Everything", or what it takes), one always on; Shapes and Tape too since those tools landed (decision 76); GoodNotes' Images, Equations and Sticky Notes: not doing (the drawing box has none) |
| Take Screenshot (copy the selection as a picture) | have (2026-10-08): what's chosen on white, copied at once, with Share and Save; from the lasso's bar and the Object Menu's More |
| Convert handwriting to text | have (2026-10-08): Apple's on-device recognition, the words shown beside the ink to correct, then a text box in the ink's place, as tall as the writing; one Undo brings the ink back; Claude's `convertHandwriting` |
| Edit handwriting as text, Restyle | not doing (Goodnotes' own AI) |

## Pen gestures, tools and settings — have, plus next

| GoodNotes | Here |
|---|---|
| Scribble to erase | have (2026-10-08, native-plan decision 78: the pens, on by default, a switch under Pen Gestures in the paper menu; back and forth across the writing; erases the pen strokes mostly inside it that it passes over three times, and errs on keeping ink; one Undo brings them back; iPad and Mac) |
| Circle to lasso | have (decision 78: a loop drawn with a pen round writing, then held on, becomes the lasso's selection; letting go gives the pen back; on by default; iPad and Mac) |
| Laser pointer (dot or fading line) | have (decision 78: a tool; Dot follows the Pencil, a hovering Pencil or the pointer, Trail fades a second after; red; never saved; iPad and Mac) |
| Ruler | have (decision 78: iPad, PencilKit's ruler from the Ruler button or the paper menu; Mac, Shift held while drawing rules a straight line at 15° steps rather than a ruler to place with the mouse) |
| Zoom Window, auto-advance | have (since 2026-10-06 its button is in every toolbar width, explained the first time it opens; the strip shows its advance edge, the page where Next line goes, it wraps to the next line at the line's end, and moving on by itself can be turned off: native-plan decision 59) |
| Moving about a long page (page thumbnails, outline) | have (2026-10-06: the drawing box's page overview, with Top and Latest; decision 59) |
| Two-finger tap undo, three-finger tap redo; three-finger swipe undo/redo | have (swipes since decision 78, iPad; the Mac's trackpad swipes are macOS's, ⌘Z and ⇧⌘Z there) |
| Disconnect Apple Pencil (draw with a finger) | have (decision 78: Draw with Finger in the paper menu, this iPad's; off, a finger scrolls from the first touch once a Pencil has written here) |
| Hover preview | PencilKit's, where the iPad supports it |
| Tape (hide words, tap to reveal) | have (2026-10-08, decision 76: colours, solid, striped, dotted or checked; widths as presets; a tap lifts it, a second lays it down, never saved; also in a note's picture of the page, as GoodNotes reveals in read-only mode) |
| Straight tape; Remove all tape | have (straight by default; the Tape tool's eye menu: Reveal All, Hide All, Remove All Tape) |
| Tape patterns from the Marketplace; your own pattern images | not doing (four patterns in any colour cover memorising; a Marketplace isn't writing) |
| Writing on tape (shown over it) | not doing: tape lies over all the ink, so what it covers is hidden whatever was written when (its point) |
| Shapes tool (rectangles, ovals, lines, arrows; fill) | have (2026-10-08, decision 76: AutoShape, Line, Arrow, Double Arrow, Rectangle, Ellipse, Triangle, Diamond; outline colour and width, fill; the lasso moves, resizes, turns, recolours and refills them; draw and hold still makes ink) |
| Shapes: connectors, rounded corners, text in a shape | not doing (diagramming; a text box over a shape does the same) |
| Paper: plain, lined, grid; dark paper | have (dark in Dark Mode, or Dim paper's one tap: dark whatever the appearance, this device only); dotted have (2026-10-08, decision 76) |
| Search handwriting | have (2026-10-06: read on the device by Apple's text recognition and found by search; native-plan decision 58) |
| Stickers/Elements, images, sticky notes, audio, comments, presentation mode | not doing (not writing) |
