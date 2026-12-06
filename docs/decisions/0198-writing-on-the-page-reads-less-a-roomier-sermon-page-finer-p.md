# 198. Writing on the page reads less; a roomier sermon page, finer pens, a finger selects with the Pen on (2026-11-09)

Status: In force. Area: Writing and ink. Amends 184 (the sermon page's size). Amended by 233: the ruled lines in rooms are gone, at the author's word.
Lane bible-ink-speed (docs/lanes/bible-ink-speed.md). Shipped in 0.156.0. Tests: BibleInkSpeedTests, BookPenTests, SermonExtrasTests,
ClaudeOpsTests (pen sets), PencilOnBibleUITests, BookPenUITests, `SpeedUITests.testWritingOnTheBible` (in the gate).

The author, 2026-11-09: "slowness of writing on the bible + a bit when opening a new sermon, make the sermon default size 3 button clicks to
right + bottom from current sizing. The lines when I open are also not required for room under verses if it will make it slower. Also, there should
be smaller font options for the pen". Then: "even when pen dropdown is chosen, if I hold on text with my finger, it will still highlight it".

- **A stroke reads only what it changed.** Sampling while writing found each page stroke making every note card re-read the study's writing,
  each word stroke re-reading every mark in the chapter, and room and margin strokes decoding every record. Now a page stroke leaves
  `notePictureStamp` alone, a word stroke patches its one mark, and a room or margin stroke reuses the other records' drawings, but only when
  they were worked out one writing revision before and their records haven't been saved since; anything else reads them all, so strokes
  from another device always show. Make room redraws the page, not the study. The gains are modest on a shared Mac: see the pitch's Proof.
- **Opening a new sermon wasn't improved.** Nearly all of it is SwiftUI building the box.
- **A new sermon page starts 1900 × 3000**, three Add room presses right and below, at the usual zoom. Pages already written on keep their
  width. A picture of a wider page shows its writing, by the export's rule, so the room doesn't shrink the notes.
- **The ruled lines stay.** They had no samples while writing in a room.
- **Finer pens.** Ball, brush and pencil have five thicknesses (1.0 is the format's floor, which older devices enforce). A saved pen gains only what's
  finer than its own finest and keeps his choice. A pen set's three styles with no sizes apply to the three thickest.
- **A finger selects under the Pen** on the Bible and books, by holding (the app's own taps still rest), unless Draw with Finger has the finger
  writing, and not for a second after the Pencil's last touch, so a resting hand selects nothing.

What would change it: writing that still feels slow on the real iPad (measure stacked tiles there), or a palm that still selects.
