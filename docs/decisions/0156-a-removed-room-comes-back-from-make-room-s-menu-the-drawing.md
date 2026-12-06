# 156. A removed room comes back from Make room's menu; the drawing box's tools in reach; export counts only written pages; three kinds, three colours (2026-10-29)

Status: In force. Area: Notes and ink. Lane: docs/lanes/ni-ink.md (items W1-17, W1-33, W1-34,
W1-48, W1-49 of the next-wave list; W1-18 parked). Amends 102 (Make room), 133/136/138 (the
drawing box's head and tools), 80 (the content colours) and 57 (sermon capture on the iPhone).

The author marked every remaining next-wave item Build on 2026-10-29. Built on Claude, reviewed before
code and on the branch by the ux-integrator and the data-safety-reviewer.

- **A removed room comes back (W1-17).** Remove Room keeps the room with its writing; Make room's
  hold menu ("Restore Removed Room (12 Oct, 24 strokes)") and the words' edit menu ("Restore Removed
  Room") on that verse or paragraph bring it back through the page's own event, after pending
  writing is kept. Only rooms with writing are offered; on a book's page a room is found where its
  anchor places it. The ink bar's Undo never changes or brings back a room removed since. N3's
  leaves retire this route.
- **The drawing box's tools in reach (W1-33).** The wide row has a ⋯ of its own (Clippings…, Pen
  Sets, Export…, Writing Tips, Clear); nothing in it is also on the row. The eraser shows what it
  takes when that isn't everything; Draw with Finger shows while on (a tap turns it off); Undo and
  Redo name their gestures; under 860 points the lasso's row leaves Copy, Cut and Delete to the
  Object Menu.
- **Export counts only written pages (W1-34).** Blank pages are left out and said so; with none
  written, Print, Share and Save are off and Claude's export says the pages are blank.
- **Three kinds, three colours (W1-48).** Question and Action have colours of their own; Prayer keeps
  its green (the Prayer page uses it). A handwritten mark's card names its kind as its menu; the
  card's actions never wrap mid-word; a sermon no longer running says Ended where End sermon stood.
- **The iPhone's sermon (W1-49).** A sermon's page opens in the drawing box in Page only on the
  iPhone until Page only has been chosen on the device; the iPad and Mac are unchanged.

Not built: W1-18 (ink drawn past its tile; not reproduced, and clipping the ink layer wouldn't explain
it), moving the floating Object Menu clear of question badges, the cited time. In the task tracker.

Tests: InkLaneTests (each fails with its fix undone: Undo after Remove Room, blank pages exported, the
kinds' colours), BindingTests (accents apart from the new colours), PageWritingTests; MakeRoom,
Questions, VerseCards, AcrossDevices and SermonCapture UI classes.
