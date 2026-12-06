# 148. A mark goes into a note only through Add to note; an ended sermon stays ended; the note editor's actions stay put (2026-10-29)

Status: In force. Area: Notes and ink. Lane: docs/lanes/ni-editor.md (items W1-04, W1-81, W1-36,
W1-37, W1-38, W1-44 of the next-wave list). Amends 95 (the note layer: Writing into) and 105.
Retired later by N2–N4 (the target as a setting, the Writing into bar).

The author marked every remaining next-wave item Build on 2026-10-29 ("I want this done asap") and
answered "Where highlights and ink go" with **1a**: a mark goes into a note only when you tap Add to
note; the note you're writing into ends on Save, ×, End sermon or leaving the passage, and shows in
the reader with a ×. Both tours had hit silent attaches three times each; the Jonah 2:1–2 note had
taken 12 marks from Ephesians, 1 Peter and John.

- **Marks (W1-04).** A new highlight, passage highlight, highlighter stroke or ink on the Bible's
  words goes into no note (`noteForNewMarks` is nil). Add to note (the selection bar's, a peek's, a
  preview's, a Cross refs row's) files the highlights and ink lying within the words into the note,
  once its words are kept (`StudyActions.fileMarks(within:into:)`), and says "and N marks". Margin
  and room writing still go into the note written into while it shows on the chapter in view or its
  page is open: that is writing on the note's page, not a mark.
- **Writing into ends** on the bar's × (the iPhone chip's ×; the menu's Stop went), Save note in the
  editor or a study answer (not saves by themselves), End sermon, closing the note in the editor or
  the editor taking another note, and going to a chapter the note doesn't show on (its verses,
  attachments, marks, ink, margin and room writing, or a sermon page's passages). It is restored at
  launch only onto such a chapter. A note on another chapter opened from a list isn't written into.
  With a note written into and none in the editor, Add to note opens it, so it goes into the note
  the bar names.
- **Ended sermons (W1-81).** End sermon is remembered on the device (`endedSermons`, a view
  setting); opening a page of an ended sermon, or of a dated sermon no longer running, shows the page
  without entering it, and launch doesn't bring its banner back. Opening the sermon itself enters it.
- **The note editor (W1-36).** Draw, Prompt, the status, Discard and Save note are a bar pinned under
  the scrolling note (above the iPhone's keyboard). A new note says where it will be filed. A switch
  the note can't save itself for asks — Save note (or Accept) [and continue], Discard [and continue],
  Keep editing — instead of an OK-only alert, only for the editor and words it asked about; no
  Discard while the box is open or a handwritten page isn't named by the saved words yet.
- **Notes list (W1-37).** In a column under 420 points on any device the filters fold behind
  Filters; the colour filter lists the colours the highlighter and your styles make; Move to Trash in
  a note card's menu (its unsaved words saved first).
- **Spoken words (W1-38).** While VoiceOver runs, the editor's value is its words without markers
  (a handwritten page by name); other assistive tools keep the kept text.
- **Study methods (W1-44).** Step changes, Later, Skip, starting and resuming ask with the same
  dialog and continue; a step's references are links.

Tests: NoteTargetTests (every new rule; seven of them failed on main e8332aa with 16 failures),
NoteLayerTests, FacingPageTests, ChapterSpliceTests and BookPenTests changed on purpose;
NoteLayerUITests (Add to note and the ×), FacingPageUITests, NotesListUITests,
SermonCaptureUITests. Parked: a study method's topic and title sync, its 35-point Type button,
the Trash message's Undo (the task tracker).
