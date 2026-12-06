# 253. A commentary's note starts at the writer's words: the verse an older work reprints folds behind As printed (2026-12-05)

Status: In force. Area: Library and reference data. Lane printed-verse (docs/lanes/printed-verse.md). Shipped in 0.172.0. Tests:
`PrintedVerseTests`, `PrintedVerseSourceTests` in tests/test_native_source.py.

The author, 2026-12-05: "Some of my commentaries have an issue where they merely also put in the verse they are talking
about, like I think Geneva is one of them, tends to be the older ones." Shown the choices on a design canvas, he left
both to the lane ("Y1: your choice. Y2: your choice."). Numbered 253 because 245, 246, 248, 251 and 252 were held by
landings queued that day and 249 and 250 were skipped by one of them.

- **Twenty-five named works** (`PrintedVerse.works`: Geneva's notes, Matthew Henry, Calvin, Trapp, Simeon, Catena Aurea,
  Chrysostom, Luther, Godet, Hodge, Bridges, Leighton, Alexander, Bonar, Plumer, Lange, Ironside, Mackintosh, Eadie, the
  Treasury of David, Fairbairn) print the verse before each note. **The note is shown from the writer's first words**
  in every place a commentary's note is shown: the commentary tab linked to the Bible, Verse by Verse, the study
  column's Commentary tab, the iPhone's Compare, Every source on this verse (opening words and the note in full), At a
  glance's lines and the margin's gloss. One memo (`PrintedVerseMemo`) answers for all of them, so a note never reads
  two ways. Quote in a note and Keep as clipping take the note as it is shown.
- **The verse is known by its own words, never by look**: the note's opening is aligned, word by word in order, with
  the verse (and the verses after it) in KJV, ASV, Geneva, Darby and YLT from the library's `bible`. Three forms fold:
  Geneva's verse with its keys, a verse as its own paragraph or paragraphs (Calvin's English, his Latin and the place
  line over them), and a verse run into the note (Trapp). A short verse, a lemma, a note that would be left with
  fewer than two words, a work not on the list and a passage longer than the words kept for it (a verse and the forty
  after it, 900 words) are left exactly as they are. The Fourfold Gospel and Kretzmann weave the verse through their
  comments and are not on the list.
- **As printed** is a small disclosure on the note's own verses row, only on a note that has a reprinted verse. It opens
  the verse as the work prints it in a quiet block over the note, and closes it; closed at first, closed again when its
  row takes another note, never saved. No setting and no "show all" switch.
- **Geneva's notes stand beside the words their keys mark**: each note is its key, the marked words in bold (up to the
  clause's end, never ending on "the" or "of"), then the note, one paragraph a note in the verse's order. Keys that
  don't pair fold plainly.
- **Nothing in the library changes.** The rule runs when a note is drawn, once a note, and is kept; `library.sqlite3`,
  its build and what the iPad downloads are as they were. The book reader keeps every word (notes, highlights and ink
  on a commentary read as a book are anchored to its text), and so do search, Where they differ, Ask my notes, `wol`,
  the MCP tools and Claude's `quote` op.
- **Measured on the whole library, read-only (2026-12-05):** 48,325 of the 25 works' 68,776 notes fold (Geneva 14,245
  of 14,695). A fuzz of 140,000 made-up notes lost no word: the reprinted verse and the note between them hold every
  word of the source. The slowest chapter to take apart is Psalm 119 (0.18 s on the Mac for Bridges, once); all but
  three of 8,244 chapters take under 0.1 s.

What would change it: a work found to print its verse that isn't on the list is added to `PrintedVerse.works` after a
read-only run over its notes; a work whose notes fold wrongly comes off it. Folding at build time (in `server/`) was
turned down so that the source's text stays whole for every other reader.
