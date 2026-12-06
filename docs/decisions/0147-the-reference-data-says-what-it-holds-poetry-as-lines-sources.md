# 147. The reference data says what it holds: poetry as lines, sources in their own encoding, Strong's searchable, a missing Bible named (2026-10-29)

Status: In force. Area: Library and reference data. Lane: docs/lanes/data-honest.md (items W1-92,
W1-50, W1-51, W1-31 of the next-wave list; the author marked them Build on 2026-10-29, and his pick 5a
was poetry lines from his own NASB95 e-book, kept private). Amends 5a's notes build (a `lines`
table), 66 (the Bible on the page), 69 (facsimiles) and 74 (commentaries).

- **Poetry as lines (W1-92).** `scripts/nasb95_ebook.py notes` reads where each line of poetry
  begins from the e-book's layout (a line at x 100.8, where prose begins at 72 and a wrapped
  remainder at 115.2; checked over the whole book: 21,101 such lines, 21,099 placed in 7,764 verses)
  into `nasb95-notes.sqlite3`'s `lines` (verse and character offset only, no text; kept, like the
  notes, to verses whose e-book text is the vault's). The reader starts each verse of poetry on its
  own line, number first, makes each line its own paragraph with its wrapped remainder hanging, and
  breaks before a footnote letter at a line's start; prose is unchanged, and the lines don't depend
  on the Notes switch. Anchors are offsets in the verse's words, so notes, highlights and selections
  are where they were; ink drawn across several words of a psalm in prose sits off them once those
  words become lines, as a narrower window already does (the author had none in any poetry book,
  counted 2026-10-29). Copy still gives a verse's words as one line.
- **Sources in their own encoding (W1-50).** SWORD's Smith, ATS and Lightfoot modules name no
  encoding and are cp1252; they were read as UTF-8, so 2,335 of Smith's and 548 of the ATS's
  articles showed �. `server/sword.py` takes an encoding per module (`server/library.py`'s
  `SWORD_ENCODING`; Barnes's stray cp1252 bytes in UTF-8 are read one by one), and an entry whose
  words would change length keeps its old reading, so a page's offsets hold. Wesley's and McCheyne's
  modules name no encoding but are UTF-8 and stay as they were. Lange, Trapp and the Expositor's
  Greek hold U+FFFD in their downloads and can't be fixed here (logged). Where a saved key, quote,
  context or paragraph quote holds U+FFFD and the exact match fails, U+FFFD matches any one
  character at the same length (`ReplacementMatch`: marks, ink, writing, clippings, and the 13 ATS
  article keys topic studies and clippings name).
- **Known gaps said (W1-50).** `library.sqlite3`'s `gaps` names what a commentary's source lacks:
  K&D's Song of Solomon and Philemon in the Family Bible Notes and the People's New Testament
  ("K&D has no Song of Solomon in this edition." where it said "has nothing on"), and the 21 book
  introductions the Free Use Bible API cut at 32,767 characters ("(cut short in the source)";
  SWORD's Clarke has no introductions to replace them).
- **Strong's searchable (W1-51).** Strong's three volumes, CCEL's page images, are read on this Mac
  with Vision (`scripts/facsimile_ocr.swift`; about 880,000 words over 1,208 pages, kept beside the
  download), and the words lie under the images as an invisible text layer in the PDF the build
  makes, each over its own letters; words read with low confidence, and Greek and Hebrew, are left
  out, never guessed. The scan search the other facsimiles have now works on them; the page image
  stays what's read.
- **A missing Bible named (W1-31).** One wording, `BibleCoverage`: "JPS has no Romans (Old
  Testament only) · NASB95 here", in the Bible menu, the toast on choosing it (which said "JPS on the
  page" over NASB95) and the title of a tab of its own ("NASB95 · Romans 8 (JPS has no Romans)").
  Side by side's add pills dim with three Bibles on and say "Three at most: turn one off".
- **Cut, and logged in the task tracker:** Every work's totals that disagree (CRAWL-PAGES-32), the
  Father study's plain "Matthew 6:15" (the words worker's views), Josephus's encoding (books carry
  anchors), Compare translations' own limit wording.

Tests: SwordFormatTests (`test_sword.py`), EbookReadingTests (`test_source_repair.py`),
`test_library.py`, `test_facsimiles.py`; ChapterExtrasTests, ReplacementMatchTests,
BibleCoverageTests. What would change it: another edition of Lange, Trapp or the Expositor's Greek;
the author wanting a psalm's lines kept by Copy (decision 65); an open copy of K&D's Song of Solomon.
