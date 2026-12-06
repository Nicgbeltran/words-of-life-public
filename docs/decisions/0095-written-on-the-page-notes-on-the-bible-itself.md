# 95. Written on the Page: notes on the Bible itself (2026-10-15, 0.77.0).

Status: In force. Area: Notes, ink and writing. Amended by 134: the note strip is the Writing into bar, one line at
the top of the page at every width (no verse-number tabs, no count, no Start offer on the Mac and iPad). Amended by 241 (lane side-margins): the margin is 300 points each side of the text at every width, and the page moves sideways where it's wider than the tile; Note's 250 and Study's half page are retired.

The author, sketching on the iPad: notes felt like "such a separate page", because highlights and underlines landed on the note's paper, not the Bible. The design is docs/written-on-the-page.md (research into paper study Bibles and ink apps; the board (link withheld)). He chose on the choices canvas (link withheld): "1 do both 2 do b 3a 4a 5a". It was built in four lanes, with notes in docs/lanes/:
- **The open note is a layer** (lane 1).
  - Each window has a "writing into" note, set when a saved note opens, from Title, from Start a note, or on the strip.
  - A highlight made then carries the note (`Mark.noteUID`) and attaches it at those words (NoteAttachment). Taking it off takes the words back out, unless another of the note's highlights covers them.
  - With no note open, a highlight is only a highlight. The strip offers "Start a note from these marks".
  - **Title** (in the selection bar's `actions(level:)`) names the note after the selected words and underlines them in blue (`Mark.role` "title").
  - The 44-point strip at the page's right edge shows the note, its passage and count, with the chapter's other notes as tabs. It shows at a page width of 440 points or more, the width offered, never the size class.
  - A bracket in the text's gutter covers the note's verses.
  - Ops: `highlight` takes `note`; `titleFromWords`.
- **The Apple Pencil writes on the Bible with no mode** (lane 2).
  - Reader options › "Apple Pencil writes on the Bible", on by default, per device. A Pencil recognizer on the text view takes the Pencil. Every other gesture in the text view, except the page's own writing (below), ignores it, so a finger scrolls and selects.
  - Ink has kinds (`ScriptureInk.kind`, `.noteUID`). **underline** and **loop** are anchored to the words they mark and redrawn from those words' line rects at every layout, so they split across lines when the text reflows. **free** is as before.
  - The ink bar is the tool chooser, and its highlighter makes real highlights. A Pencil double-tap or squeeze toggles the eraser.
- **Writing on the page** (lane 4, `PageWriting`, Model/PageWriting.swift).
  - **2B:** a highlight opens three ruled lines of room under its verse, written in with PencilKit. Empty room goes when the chapter is left. Written room stays.
  - **4A:** the gloss column becomes a writing margin on the right: Reader options › Writing margin Off / Note (250 pt) / Study (about half the page). Writing beside a verse makes or extends its section.
  - Sections fold to one line, with a title and a count, plus Fold all and Open all.
  - Rows grow through the verse paragraph's `paragraphSpacing`, set from the writing's SAVED height (never a measured view). The room's line break sits outside the verse's words, so anchors don't move.
  - Archive `page_writing`, `wol writing`, MCP `page_writing`, op `pageWriting`. Claude never writes strokes.
- **Maps** (lane 3).
  - A verse pasted on a handwritten page (Add to note's or Copy's shape) can be a verse card: the reference, a fold, and the words read from the library now, with his highlights on them. More › Turn Pasted Verses into Cards. Only the boxes' `card`/`folded` flags change, never a stroke.
  - A note whose pages quote verses from 3 or more books is a map. Each verse it quotes gets a "↗ Map · title" gloss beside it in the reader, and the page asks once "This is becoming a map. Give it a title?".
  - Op `verseCards`. `get_note` and `wol note` list `verse_cards` and `map`.
- **At the merge.** The writing margin's canvases keep the Pencil:
  - Lane 2's recognizer ignores touches that land in a `PageWritingLayer`, and leaves that layer's gestures alone, so a stroke in the margin is never also ink on the words.
  - The export fixture was regenerated with all four together.
- **Not built yet:** the facing page (the strip opening into the note's page with its verses), typed margin lines on the Mac, room by pulling verses apart, first words read from a folded heading's ink, maps filed under topic studies, and Study width's smaller type.
