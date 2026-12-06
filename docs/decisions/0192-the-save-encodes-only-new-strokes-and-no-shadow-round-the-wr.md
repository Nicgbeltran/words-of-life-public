# 192. The save encodes only new strokes, and no shadow round the writing page (2026-11-05)

Status: In force. Area: Look, layout and first use.

The author, 2026-11-05, on 0.133.1 (174): "it is often reallty laggy to add text to the sermon notes, I write and it adds it like
3-4 second later", and "if the shadow effect takes a lot of memory to do, remove it I don't really care for it and if it makes
things harder and slower I want it gone".

**Decision.** Amends decision 186.

- A page's save encodes only the strokes it hasn't seen: each stroke's canonical body and each element's canvas body are kept
  once worked out (`WritingBodies`), a function of the value alone, so what's saved doesn't change. The recovery copy encodes the
  baseline off the main thread. On a page of about 450 strokes (his fullest holds 442) the freeze at each pause went from 0.67 s
  to 0.18 s on the iPad simulator. Since 2026-11-21 the bodies are kept in two halves, never emptied whole, each holding four
  times the most strokes a page may have (40,000): his pages had grown to 1,728 strokes, the first limit (5,000, all dropped at
  once) emptied in the middle of a whole-page lasso move, and halves of 8,000 made every save of a page past about 4,000 strokes
  work the whole page out again (docs/reliability/a-lasso-round-verses-and-writing-froze-the-page-2026-11-21.md,
  docs/reliability/moved-ink-stayed-where-it-was-and-big-pages-2026-11-21.md).
- No shadow round the writing page or what floats over it (the page, the pens and Undo pills, the sermon scroll's rows, the Zoom
  Window, the app over the box, the Memory page beside it, the Bible's sermon bar): hairlines where an edge is needed. The Object
  Menu's Shadow switch stays, as his tool.

Limit in `SpeedUITests.testWritingOnAFullPage`: 0.25 s. See docs/lanes/full-page-writing.md and
docs/verification/full-page-writing.md. Tests: SermonBoxTests `testAKeptBodyIsWhatEncodingGives`, SpeedUITests;
`test_a_save_encodes_only_the_strokes_it_hasnt_seen`, `test_no_shadow_round_the_writing_page`.
