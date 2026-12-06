# 129. The library's subjects, and where the library cites a chapter or a book (2026-10-20)

Status: In force. Area: Library and reference data. Amends 23 (the Topic Guide) and 115 (the Library).

The author, 2026-10-20: make the library far better by finding the topics books cover, a mental model
and a UI to search by them, more open Brethren writing (William MacDonald), a skill for adding
content with its verses always linked, and the verses a book cites shown on the verse, the chapter
and the whole book.

- **Subjects, not topics.** `shared/subjects.json` holds the library's subjects: 193 in 19 areas, by
  hand, each with its words and the Nave's/Torrey's/Thompson/MacArthur topics whose verses anchor
  it. "Topic" stays a topical index's entry (the Topics group); "subject" and "area" are the map's.
- **Placed by three signals.** `server/subjects.py` places every classic book section, Spurgeon sermon
  and vault document (`subjects.sqlite3`, derived reference data sent to the iPad): meaning (new
  `section` and `sermondoc` kinds in meaning.sqlite3), the subject's words in its title and text
  (rarer words weigh more; references don't count as words), and the verses it cites among the
  anchors; kept where two agree or meaning is strong. A work's subjects are its share over the
  library's, so no book is "about God".
- **Where it shows.** The Topic Guide's first page is the areas (the six fixed examples retired); a
  subject's guide leads with In the library. The Library's Subject filter became About (areas, then
  subjects; Browse all subjects); its search names subjects and topics (the Topics look-up field
  retired) and a typed passage lists every work citing it. A book's contents show its subjects and
  the Bible books it cites.
- **Everything by Verses, Chapter and Book.** Context's Everything group has a scope kept per
  device: the works on the verses; a bar a verse for the chapter; a bar a chapter for the book; the
  works citing it most. A reference overlapping the chapter counts, clipped to it.
- **Content.** Müller's Narrative (four parts), his condensed Autobiography (the author's copy, kept out
  of Git), MacDonald from plymouthbrethren.org (his permission, CC BY-NC-SA 4.0), Chapman's Choice
  Sayings, eight of Pink's books from CCEL. A book whose text the library has as a commentary
  (Mackintosh's Notes on the Pentateuch) isn't added again. The `add-library-content` skill is
  the way in.

Shipped in 0.100.0 (lane Topics, docs/lanes/library-topics.md). Tests: test_subjects.py,
test_books.py (the new readers), test_citations.py (spread), SubjectsTests, MeaningTests,
SubjectsUITests. Would change: a model pass labelling sections where the three signals are weak
(allegories, narratives), or the author renaming subjects and areas.
