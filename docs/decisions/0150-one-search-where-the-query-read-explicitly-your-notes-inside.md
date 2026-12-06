# 150. One Search: Where, the Bible's query read explicitly, Your notes, Inside the books (lane search) (2026-10-29)

Status: In force. Area: Search and organizing. Lane: docs/lanes/search.md (items W1-14, W1-67, W1-68,
W1-76, W1-45 of the next-wave list). Amends 119 (Search as a tab) and 91 (Ask my notes). Number taken
on the branch; the merger renumbers it if another lane's lands first.

The author marked all 91 remaining next-wave items Build on 2026-10-29 ("I want this done asap"); D22's
pick: scope and help first, operators only parsed explicitly. Reviewed before code and on the branch
by Claude's ux-integrator. Reads only: no model, op or study write.

- **Where.** A menu under Search's field with the notes list's Book choices (All books, the
  testaments, the groups, the book being read, every book) narrows the Bible and Your notes; a search
  asked from elsewhere starts at All books.
- **The query, read explicitly.** Words all in one verse, "phrases" (straight or curly quotes), prefix*,
  OR (or "or" between two words, as the Greek search reads it), -word / NOT word / AND NOT word. Every
  word typed is quoted; only these operators reach FTS5. NEAR and parentheses are said, never searched
  for as words. `wol bible` and MCP's `search_bible` read it the same way (server/store.py `bible_query`).
- **Every verse, a page at a time.** "N verses, in M books" at the top ("Looking…" before the first
  answer), the Greek search's By book chart (shared), the words FTS5 matched lit (its own
  `highlight()`), "Show 50 more of N verses". A long press peeks at a verse on the iPhone and iPad.
- **One entrance.** Your notes (what All notes lists for the same words and place, through the notes
  list's own matching; All N in Notes), By meaning, Inside the books (with Search the Library for
  "…"), then the Bible. OR and left-out words search only the Bible. Help with Try chips, each finding
  verses in NASB95.
- **Ask my notes** says why a model failed in plain words, with Try again; the question stays.

Tests: BibleSearchTests (the query, scope and pages, highlight marks, Your notes, plain failures),
ModelTests, `test_store.py` (the same grammar in Python). What would change it: the author wanting
proximity search, or Search's groups in another order.
