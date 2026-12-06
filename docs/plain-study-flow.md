# The plain study flow: a new user's walkthrough (2026-10-16)

The author, 2026-10-16: the design is "really, really overwhelming and confusing … when I'm
handwriting notes". The Greek beside the Bible is noise ("most of the time I don't use those
words"); writing on the Bible isn't as clear as on the note's page and erasing lags ("They should
be the exact same level of quality"); opening room is a struggle ("highlight a section and then
tell you to open it, and then you choose how much"). What he wants first: "really easy
cross-references to verses. Especially for a verse, I want to know all the cross-references for
every verse", then writing on the Bible, opening room under it and making notes from that.

This is a walkthrough as someone who has never seen the app, on the iPad (an iPad Air 13-inch
simulator, iOS 26.5, landscape, the debug-hooks Release build of 0.80.2, a fresh study with NASB95
and the full reference library, every setting at its default), doing only that flow on Romans 8.
Screens are in `.local/newuser/` (private).

## What a new user meets

1. **Greek beside nearly every verse.** The glosses column opens with a Greek or Hebrew "key word"
   on almost every verse (κατάκριμα, νόμος, ἀδύνατον, πνεῦμα …; Reader options › Key word of each
   verse is on by default). Cross references show on a few verses only, as the words "Cross
   references" with no reference in them. The one thing he wants first is the thing the margin
   hides.
2. **Cross references are third in line, and cut short.** Selecting a verse opens the study
   column's Commentary tab; Cross refs is the third tab, under a block of note buttons that takes
   half the column. The list stops at 6 ("Show more" then stops at 40).
3. **The selection bar is nine unnamed icons.** Note, Write by hand, Title, Greek, Cross references,
   Copy, Make room, Memorize and More, then the highlight colour: at the iPad's width beside the
   notes they're all icons, so nothing says which writes, which opens room, which finds references.
4. **Make room asks a question first.** Six sizes (2, 4, 8, 12 lines, half a page, a page) before
   anything opens; once open, the room never grows, so writing that runs on means guessing again.
5. **Three kinds of ink.** The Bible's words have their own ink engine (the box's pens drawn by
   the app), the margin and room a fixed fine black PencilKit pen, the note's page PencilKit with
   the box's pens. The same Pencil writes three different lines. Erasing on the Bible redraws
   every mark in the chapter and saves the study at each touch of the eraser.
6. **Writing on the page doesn't count as "your writing".** After an underline and two lines in a
   room under 8:2, the notes column still says "none in Romans 8 yet".
7. **Closing the handwritten page leaves an empty note open.** Write by hand, then Close with
   nothing written: the column shows an empty "New note" editor (Draw, Prompt, Save note).
8. **The notes column repeats itself.** With no note: "+ Note" and "Write by hand", then "Note on
   Romans 8", "Write by hand" again, "Select verse 1", "Start sermon notes"; the start-a-note hint
   stays after a verse is selected. Above them "Respond in prayer… Carry into practice… Prepare
   for Sunday…" and "Start a study / Saved studies…", which the reader's head offers again
   (the praying-hands icon).
9. **The toolbar is eight icons.** Only Sermon has a name. The way to write on the Bible is an
   "A" in a circle.

## What changed (decision 105, 0.81.0)

By finding (docs/native-plan.md decision 105 has the detail and the checks):

1. The glosses lead with cross references on every verse that has them; the key word is off by
   default (Reader options keeps it).
2. The study column opens on Cross refs, first of its tabs, and lists every cross reference.
3. The selection bar names Note, Write by hand, Make room and Cross refs; the rest is under More.
4. Make room is one tap: as much as the verses want, growing two lines ahead of the writing.
5. The Bible's fountain pen, ballpoint and pencil write with PencilKit's own tools, as the note's
   page does, and every kept mark is drawn by PencilKit; the margin and room write with the same
   pen. The eraser saves once, when it lifts (600 samples over 150 marks: 1.14 s → 0.006 s).
6. The notes column counts writing on the page (ink and room or margin writing) on the verses.
7. Closing an empty handwritten page closes its empty note too.
8. The notes column's study tools (Respond in prayer, Carry into practice, Prepare for Sunday,
   studies) are one menu, and the repeated start-a-note buttons are gone.
9. The toolbar's ink button is named Pen; Read together moved into the page's More.

Not changed on purpose: the one-tap word card (decision 94, asked for on 2026-10-16) still shows a
word's Greek or Hebrew; the Words tab is still there, last.
