# 186. Sermon box: End sermon, moving the page, Add room, and the Notes tab (2026-11-04)

Status: In force; amended by 245 (2026-12-05: a leaf's tab takes the Notes tab's place and gives it back as a sermon's does, and another page opened over a live one saves it and puts it behind). Area: Look, layout and first use.

The author, 2026-11-04, on 0.133.0 (172): "it freezes before it lets me move", Add room "moving the question box to a random spot and then it comign back", "End sermon it took 10 seconds", "I don't get why the top name of the tab is "Notes"", and "why clicking write in sermon opens it in a new tab instead of taking that tab over".

**Decision.** Amends decision 184.

- The Notes tab is named for the sermon while it shows that sermon's page ("· Page" when the sermon's tab is open too), "Notes" otherwise.
- Write on the sermon's page takes the Notes tab's place in its tile, fitting the tiles so it doesn't fold. Done, End sermon or × gives it back in that place, with the tiles' sizes as they were unless he moved a divider. The reader's bar's Write and the Sermon button still open the sermon's own tab, never over the Bible's: his call whether that changes.
- Closing a sermon's own page reads no note's handwriting: it's in no note's words. A `sermon-page/…` page, a note's page moved in, still counts.
- A leaf page's save reads its place's changes before inserting its piece, and a new sermon page's first save skips the whole leaf's reading, so the study-wide index isn't rebuilt for nothing. A save waits while the page is moving.
- Room above or to the left: a picture of the page stands in until PencilKit has drawn, so words, ink and marks move as one step. Room still moves the page down or across.

Limits in `SpeedUITests` for End sermon and for moving the page after writing; the writing freeze's went from 1.5 s to 0.75 s.

See docs/lanes/sermon-feel.md and docs/verification/sermon-feel.md. Tests: SermonBoxTests, SpeedUITests; `test_room_above_moves_the_page_all_at_once`, `test_closing_a_sermons_own_page_reads_no_notes_handwriting`. The picture isn't seen by a test: it was filmed.
