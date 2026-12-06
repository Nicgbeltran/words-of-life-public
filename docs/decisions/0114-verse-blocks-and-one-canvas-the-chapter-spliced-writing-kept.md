# 114. Verse blocks and one canvas: the chapter spliced, writing kept as the Pencil lifts (2026-10-17)

Status: In force. Area: Notes, ink and writing. Amended by 125: the Mac writes in the margin and in a room with the Pen.

Lane N1 of the notes rewrite (docs/notes-rewrite.md, Way 3; the pitch, its data-safety plan and
what it retired: docs/lanes/n1-verse-blocks.md). Its two foundations change nothing the author sees;
they make a stroke cheap and keep it where it was written.

- **The chapter is spliced, never rebuilt for writing.** Until N1 every save of ink or page
  writing called `changed()`, bumped the study's revision, built the chapter's text again
  (`ChapterLayout`), set it on the text view and laid out the whole chapter (about 117 lines of
  Romans 8 a stroke), and refreshed the rest of the app. Now the reader's text is keyed by its page
  and what it's made of (marks, notes, room; `AppModel.TextInputs`), ink and writing have their own
  revisions (`inkRevision`, `writingRevision`), and a change to the text (a highlight, a note's
  pen, room grown) is spliced into the text storage as the smallest differing stretch
  (`ChapterSplice`), equal to a fresh build in characters, attributes and laid-out lines. Targets
  and chips compare by value (`TargetRef`, `KeyedAttachment`), so a pen added in one verse leaves
  every other verse's text alone. A splice waits for a stroke under way.
- **One canvas on the page.** One PencilKit canvas (`PageCanvas`, was `BibleInkCanvas`) lies over
  what shows of the chapter, the margin lane and the rooms; the per-room and per-section canvases
  and the lane's catcher are gone (each block's writing is a picture). Each stroke is handed off
  the moment PencilKit has it and routed where it began: a room, a margin section (or a new one,
  reserved by verse), or ink on the word under it (continuation marks past 60 strokes or 8,000
  points; a long stroke thinned, never cut). The eraser takes a whole mark, or a stroke at a time
  beside the text, and the ink bar's Eraser menu keeps it to one kind.
- **Kept as it lifts.** Writing beside the text is an op (`StrokeOps`): worked out on a worker,
  committed on the main actor against the record as it is then (worked out again if it changed),
  a removal taking only occurrences the eraser saw, one earlier version per eraser go, a failed
  save rolled back and kept again later, once. Ops carry their place from routing; a page turn,
  a note switch, the scene leaving, the lane moving and the layer leaving its window keep anything
  waiting. The debug builds' `WOL_WRITING_SAVE_DELAY` is now a commit hold for the tests.
- **The canvas is never the hit view.** A hit test can't know a new touch's type (the event holds
  no touches yet), so the 0.81 sheet never took one. PencilKit's drawing recognizer sits on the text
  view behind a gate deciding per touch, and the text view's gestures wait for a stroke it took
  (docs/reliability/verse-blocks-and-one-canvas-lane-n1-2026-10-17.md).

Not here (N2 to N4): the facing page, the note strip, "Writing into", earlier-version pruning, the
drawing box and cross-device convergence. No model, schema or format change.

Measured (`native/tools/profile-save.sh`, iPad Air 13-inch simulator, Release with the debug hooks
and the 1 MB stack, seeded Romans 8, 15 strokes on the words, in a room and in a section): before,
15 chapter builds, 15 text sets, 1,755 lines laid out, 15 study-wide refreshes, ink placed in
364 ms and writing in 468 ms; after, none of the first four, 5 marks placed in 0.4 ms and writing
in 93 ms. Tests: `ChapterSpliceTests`, `StrokeOpsTests`, `PageWritingTests`, `ScriptureInkTests`
(Mac suite) and `PageSaveUITests` (iPad, the gate's hooks queue; fails on 0.85.0).

Partly supersedes 104 (the lane's own canvas and catcher) and 105 (the PencilKit sheet over the
words, its delayed keeping).

**Follow-up after the landing (2026-10-18, before any release).** The project's new reviewers ran on
N1 as landed, then Codex on their fixes. The UX review: the ink bar's Undo now takes back writing in
a room or the margin, a step per stroke and one per pass of the eraser (it took back the ink
before); the eraser's menu is named **Erases**, as the drawing box's eraser filter is, and Done puts
it back to Everything; the Mac's eraser takes ink and highlights only, never margin or room writing
(before N1 it couldn't either, and the Mac has no way to bring writing back). The data-safety review
and Codex's review of those fixes: a stroke right after a new section joins it while it's made but
not yet on the page; a failed save rolls its op back (anything else waiting unsaved is saved first,
so the rollback takes back that op alone) and keeps it later from the record as it is then, a
record's ops always in order, so no unsaved change is left for a later op or Undo to fight; a
highlighter stroke, or the eraser's rub over highlights, handed over after the page turned or
another note opened is made on the chapter it was drawn on, in the note and colour it was drawn
with, and the eraser's go holds the text still like a stroke; a stroke's picture stays on its own
chapter; each earlier version an eraser go keeps holds all that the go's versions before it held, so
pruning loses none (when that would be more than one drawing holds, the erasing is refused with a
word and nothing changes; a pen and then the Eraser again start a go that erases it); Undo's step is
taken when a stroke is queued, and Undo keeps waiting writing first, so it never skips to the ink
before; Undo brings back only erased writing still missing, worked out when it's kept, and lets go a
stroke whose save still fails; writing the eraser hid stays hidden only while its erasing waits.
Seven rounds of Codex on the fixes, the last **land**; each fix has a test that fails without it.

**Draw with Finger (2026-10-18, the author's choice after the UX review of N1).** One rule for a
finger: it draws on the words, in a room, in the margin and on the note's page beside the Bible only
while the ink bar shows and the bar's toggle is on (`ScriptureInkState.fingerDrawsNow`); with the
bar hidden, or the note's page lying over the Bible and the bar under it, a finger scrolls and taps
and only the Pencil writes. Until then a finger wrote in a room or the margin whenever the toggle
was on, the bar hidden too, where nothing showed it was on. The toggle is named Draw with Finger, as
the drawing box's is. Codex's reviews of it also made a finger with the brush, a dashed pen, the
highlighter or the eraser reach the margin while the bar shows (the margin lets it through to the
ink layer, which opens a gloss on a tap and draws or erases on a drag), one stroke at a time, and a
stroke keep itself when Done is tapped mid-stroke.
