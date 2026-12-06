# 140. Add to note puts a passage in one box, sermon pages start three times taller, and the lasso takes only what it holds (2026-10-28)

Status: In force. Area: Handwriting and ink. Changes decisions 109 and 133.

The author, 2026-10-28: "By default, copying verses with the add to notes in a sermon, make it so the
default is not separate text boxes but one and there is a button next to it to choose to add with
separate boxes per verse"; "Make the default size 3x bigger for the sermon notes since I always need
to add more space"; "lasso seems to grab more than just what I highlighted in a box, test this out
and fix this".

- **One box for a passage.** Add to note on a handwritten page (the selection bar, a cross
  reference's preview or peek, Every work) puts two or more verses in one verse box: the first
  verse's number hung in the margin, the others raised in the words as a Bible prints them
  (`¹⁴`), the reference under them (`PagePassage.oneBox`, `DrawingTexts.verseBoxes`). A passage too
  long for one box or for the page goes on a box per verse, as before. One verse is unchanged.
- **Box per verse.** Beside Add to note in the selection bar, with a handwritten note open and
  more than one verse chosen, and as Study › Add Selection to Note, a Box per Verse: a box for each
  verse, as decision 109 laid them. Write by hand and Claude's `addToPage` keep a box per verse.
- **Sermon pages start three times taller.** A Blank sermon page opens 2100 units tall (the
  drawing box's usual new page is 700; `SermonTemplates.blankHeight`, `DrawingRequest.height`). A
  template's page gives three times the ruled lines under each heading (`roomScale`), less for
  many headings so the last stays on the tallest page (6000). Other new drawings are unchanged.
- **The lasso takes only what it holds.** A text box is taken when most of it lies inside the loop
  (`DrawingSelection.takes`, six of its nine sample points), as a stroke or a shape already was;
  decision 133 took a box the loop touched at all, and with it every stroke in the box's rows
  across the page, so a loop round a word written beside a verse that grazed the verse's box took
  the verse, the underline on it and the writing under the word. Writing goes with a taken box only
  when most of it lies on the box (`onBoxes`, half its points; was a quarter, or anywhere in its
  rows). Mac and iPad share the rule; a tap still chooses one box.

Tests: SelectionToolsTests (`testTheLassoTakesOnlyWhatItsLoopHolds`, which failed on the old code
with the box, the underline and the row's writing taken; `testTheLassoTakesWhatsWrittenOnTheBoxesItTakes`),
TextBoxesTests, VersesOnPageTests (one box, then Box per verse), SermonExtrasTests (2100; 40, 1000,
1960 for Points / Questions / Application); DrawingTextUITests and WritingRoomUITests now draw loops
that hold the boxes.
