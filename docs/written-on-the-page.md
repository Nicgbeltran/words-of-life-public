# Written on the Page: notes on the Bible itself (design, 2026-10-15; built in 0.77–0.80.2)

Status: **built** as decision 95, released in 0.77.0 through 0.80.2 (2026-10-16). Its note strip,
"Writing into", facing page, margin lane and room canvases are being retired by the notes rewrite
(docs/notes-rewrite.md › Retired); this page is the history of why they were made. The author drew it
on the iPad on 2026-10-15. His sketch asked for notes
that feel written on the Bible itself; then they lived on a separate page. The design board with
mockups, research and sources is (link withheld). Its source is in
`.local/design/written-on-the-page/`, outside Git because it quotes NASB95.

## What the sketch asks for

- Highlights, underlines and the rest now land on the note's page, not on the Bible. The writing
  box takes the study column's place and half the screen, which the sketch calls "too small for
  reading".
- The Bible page with a note page beside it. The note page folds ("make smaller") into a strip
  beside the Bible and opens again. Opened, it holds "all the notes + all verses that go into it".
- Selected words become a **title**, and the section is underlined by default.
- **Add to note** is the default, and there is **space between each verse** when you highlight.
- "Look at examples in real writing": paper study Bibles.

## What the research found

Readers tie a note to its verse in three ways. It sits **level** with the verse (wide margins, which
are 1.25–2 in, Crossway's ruled to the text's lines; or the facing page of an interleaved Bible,
like Jonathan Edwards's Blank Bible). It sits **on** the verse (inductive marking: key words boxed,
circled or coloured). Or it is **linked** to it (Menzies' "railways", Thompson's chains). Every
paper system fails the same way: the page can't move, so space runs out.

The digital side:

- **The scrolling margin is unclaimed.** Logos users have asked for a margin that scrolls with the
  verses for years, and no Bible app ships one. Kindle Scribe's 2025 margin anchors ink to the text
  nearby and folds into an icon.
- **Ink on the wrong words is what users punish.** In Pencil Bible, a font change moves marks onto
  the wrong words.
- **Accidental space is the warning.** Kindle's Active Canvas made phantom boxes and hard-to-read
  reflow.
- **The workable model is re-rendering by kind.** It comes from Microsoft's reflow work (CHI 2003,
  US 8,250,463). Underlines split per line, circles follow their words, brackets stretch, margin
  writing stays level with its verse, and connectors stay pinned at both ends. Kobo's fallback
  (US 11,443,103) shows the original ink as a picture when the layout is too different.

## The design

1. **The Pencil writes on the Bible, with no mode.** The Pencil marks and a finger scrolls and
   selects. A deliberate underline straightens to word edges and a loop becomes a box or circle;
   anything else stays as drawn. Every mark is tied to words and redrawn by its kind.
   (Undone on 2026-10-17, decision 106: the author hated the shaping. Every mark now stays exactly as
   drawn, tied to its nearest word.)
2. **The open note is a layer.** A "Writing into" chip names it. Every mark, margin word and room
   made on the page belongs to it. Other notes on the chapter are tabs that can be shown or hidden,
   so sermon notes don't pile up in one margin.
3. **A highlight adds to the note.** While a note is open, highlighting a verse adds it to the
   note's verse list. With no note open it stays only a highlight.
4. **Title from words.** Selection › Title sets the note's title, adds the default underline (blue)
   and draws a margin bracket over the note's verses.
5. **The margin lane.** About 250 pt wide in landscape and 170 pt in portrait, set to the text's
   lines, with none drawn since lane book-margin (2026-11-05). Writing there is tied to its verse. A verse's row grows when its writing is taller, set
   from the writing's saved height.
6. **The strip and the facing page.** The note, folded, is a strip at the page's edge showing its
   title, passage and count. Opened, it is a facing page with the title, then **every verse that
   went into it**. Each verse is quoted live with its marks and has its own ruled room (the "space
   between each verse"), followed by the note's handwriting. Margin writing beside a verse and the
   writing under it on the facing page are one record.
7. **Room between verses.** A two-finger pull, or holding the Pencil on a verse gap, opens ruled
   room. It happens only between verses, never as a side effect of a stroke.

The Bible never drops below its reading measure. In landscape the margin folds into ✎ ticks while
the facing page is open. In portrait the facing page opens over the Bible rather than splitting
the screen. On the Mac the facing page is in the study column, and the margin takes typed lines.

## Pages with a lot on them (added 2026-10-15, from two of his pages)

The author showed two heavy handwritten pages and asked how best to handle them. His archive's 54
drawings show both kinds recur. Twenty paste verses in. Three paste a whole passage (Ecclesiastes
4:1–16: 514 strokes, the chapter pasted small with footnotes, then boxed, bracketed into sections and
cross-referenced). Seven pull verses from three or more books (Titus 3:12–13: 1,341 strokes, six
verses from five books around one question). These are two different jobs:

- **Passage study → the Bible page with a study margin.** He is building a wide-margin Bible by
  hand. The pasted text is about 9 pt at 45% zoom, and the marks exist only on the copy.
  - The margin gets two widths: Note (250 pt) and Study (about half the page; the text takes its
    Narrow measure at a smaller size, still real text).
  - His section labels become titled brackets. A section grows as a block when its writing is
    taller than its verses.
  - Pasted cross-references become live verse cards beside the verse they answer, with the arrow
    pinned at both ends.
  - "Make this a map" turns a thought that outgrows its verses into a map, leaving a tab.
- **More in the margin: headings that fold** (his question, 2026-10-15: yes). A separately scrolling
  margin would break the link to the verse, and pushing verses further apart stops the chapter
  reading like a chapter. Folding keeps both.
  - A section's bracket title is its first heading. Others: Cross references (verse cards, folded to
    their references), a sermon's date, and Questions/Prayers/Actions from his marks.
  - Make one with + Heading, or lasso › Heading as with question marks.
  - Folded, a heading is one line with its count ("6 lines · 1 drawing") and its first words, read
    from the ink.
  - Rules: the section being written in stays open; Open all and Fold all; marks on the text never
    fold; search finds folded writing; the facing page shows all headings open as the note's
    outline; one level only (a section that needs sub-headings becomes a map).
  - Data: a `MarginSection` record (note, verses, title, order, folded), CloudKit-safe. Its height
    comes from saved writing plus the fold state, never from measuring the view.
- **Topic map → the free canvas, linked into the Bible.** A question that gathers verses from
  everywhere has no verse to sit level with. It's Edwards's Miscellanies, not a margin.
  - Keep the canvas, but pasted verses become live cards (open or closed, words from the Bible,
    his marks shown).
  - Every verse on a map leaves a "↗ Map · title" tab in the Bible's margin.
  - The map is filed under its question (title, topic study), not only the verse where it began.
- **How the app tells.** Write by hand on a passage offers "Write beside <passage>". The
  decision 92 page stays one tap away. A third verse from another book asks "This is becoming a
  map. Give it a title?". Existing pages stay as they are, with an optional "Turn pasted verses into
  cards" that keeps every stroke.

Since the board was made, decision 92 (0.75.0) has done his "space between each verse" on the
handwritten page. The remaining question is whether the Bible itself opens room on highlight.

## Steps

1. Pencil on the Bible with no mode. Kinds on `ScriptureInk`. Draw the box, bracket and margin-bar
   styles for real; `ChapterLayout.apply` only tints them now.
2. The note as a layer. Optional `noteUID` on `Mark` and `ScriptureInk`. `AppModel.highlight`
   adds the verse to the open note. Title with a `Mark` role. The strip.
3. The margin lane in `PageMargins`. `ScriptureInk` place `margin`. Row growth through
   `paragraphSpacing` from stored heights, never from measured views.
4. The facing page replaces `DrawingBeside` as the iPad's default writing view. The handwritten box
   stays for sermon pages and free drawing.
5. `VerseRoom`, pinned connectors, a marking legend ("mark every one" only on request), and sermon
   layers.

Each step: CloudKit-safe fields, a Claude op, Mac and iPad, and docs/ipad-reliability.md's rules
(parent-offered layout, `AnyView` branches, Release with the 1 MB stack). Also a test that changes
text size and width and checks every kind of mark is still on its words.

## The author's choices (2026-10-15, on the choices canvas)

The choices canvas: (link withheld). His answer was "1 do both 2 do b 3a
4a 5a":

1. **Heavy pages: both.** Maps (verse cards, tabs in the Bible's margin) and the study margin with
   folding headings are both wanted soon. Neither waits for the other once steps 1+2 land.
2. **B: every highlight opens room under its verse on the Bible.** Space a reader doesn't want must
   still close up: room with nothing written in it closes when the note's layer is hidden or the
   highlight is removed.
   **Replaced on 2026-10-16 (decision 102):** the author found it confusing ("opening up verses to write
   after, I find that so confusing") and asked for "simple option to open up room after and I
   determine amount of room". No highlight opens room now; **Make room** on selected verses opens as
   many lines as he picks, kept until he removes it, with a handle to resize it.
3. **A: with no note open, a highlight is only a highlight.** The strip offers "Start a note from
   these marks".
4. **A: the margin is on the right**, beside the note strip and the glosses.
5. **A: build steps 1+2 first.** That means the Pencil on the Bible, the open note as a layer, and
   highlights going into it.

The questions below are answered and kept as asked.

## Open calls for the author (answered above)

- Should the Bible itself open room under a highlighted verse, or only when he pulls verses apart
  (proposed)? The handwritten page already does it (decision 92).
- For heavy pages, build maps first (verse cards and margin tabs; proposed, since they help the
  pages he already has), or the study margin first?
- With no note open, is a highlight only a highlight (proposed), or does it start the chapter's note?
- Should the margin be on the right (proposed, where the glosses are), or chosen per device?
- Start with steps 1+2 (proposed), or with the margin (step 3)?
