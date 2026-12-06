# 103. The note's facing page (2026-10-16, 0.80.0; Written on the Page, step 4).

Status: In force. Area: Notes, ink and writing.

- **Opening and folding.** A tap on the note strip opens the note written into as a page beside the Bible. "Make smaller ›", or another tap on the strip, folds it back.
- **Where it opens:**
  - On an iPad in landscape it goes beside the text, about 40% of the width, held between 480 and 560 pt, and only while the Bible keeps its reading measure.
  - Otherwise it goes over the Bible, leaving 64 pt of the verse column's edge, which folds it when tapped.
  - On the Mac it takes the study column's place.
  - Open or folded is per-window state, never stored.
- **What the page holds:**
  - the title, passage, date and verse count;
  - one block per verse that went into the note, in Bible order. Each quotes the library's words with his marks and has ruled room under it. That room is the note's margin `PageWriting` section beside the verse: one record, shown in both places.
  - the note's handwritten pages, which open the existing drawing box;
  - the typed words, in the existing editor.
- **Which verses count:** the note's attachments, its marks and its written margin sections. Its own anchor counts only when there are none.
- **Claude:** op `showNotePage`.
- **Not built:**
  - the margin folding to ✎ ticks while the page is beside it (the lane is off then, and its writing shows in the glosses' column);
  - "Show only my marked verses";
  - the iPhone page;
  - writing in the room on the Mac.
- Lane notes: docs/lanes/laneA-facing-page.md.
