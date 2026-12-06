# Content plan, second round (2026-11-21)

The author, 2026-11-21: "download ALL the suggested things into word of life for content. I will decide on paid". The suggestions are
the research report `.local/research/reports/Library content to add next.md` and its seven notes (not in Git; seven researchers and a
report writer, 2026-11-21). The way the work ran is in docs/lanes/content-add-all.md; the decision is 202. What is left for the author
(paid works, accounts, permission questions with a draft email each) is in `.local/research/content-add-all-decisions.md` (not in Git).

Every licence was re-read at its source on 2026-11-21 before anything was downloaded (35 sources; the verbatim quotes are in the session
notes, `licence-recheck-2026-11-21.md`). Project Gutenberg's www host answered 503 all day; its files came from the PGLAF mirror, the
same files.

## Lanes

| Lane | What came in | Landed | Where it is |
|---|---|---|---|
| sproul | Sproul, *Everyone's a Theologian* (his own copy) | f6209f6 | books (`PERSONAL_BOOKS`); `read_pdf_book`'s `drop` and `subheads` |
| ccel | 22 CCEL classics: six Bounds, Baxter's *Rest*, three Watson, *The Holy War*, *The Crook in the Lot*, Ryle's *Upper Room*, six Murray, Scougal, Guthrie, Manton's *Works* I–VIII and XX | a1f939f | books (`CCEL_CLASSICS`, `tidy_classic`) |
| datasets | Biblica Study Notes, SIL Open Translator's Notes, Manser's Dictionary of Bible Themes (2,135 flat topics); UBS Hebrew 0.9.4, unfoldingWord v92 | 6e11725 | library (`server/aquifer.py`, `server/manser.py`) |
| stem | Rossier and Dennett as commentaries; 18 short books; Knight's church history; Darby's 1,030 letters | e46e0ab | library (`server/stem.py` expositions); books (`STEM_WHOLE_PAGES`, `read_darby_letters`) |
| lives | Paton, Hudson Taylor, Carey, Livingstone, Slessor, Martyn, Bonar's *M'Cheyne*, Rutherford's *Letters*, *The Pilgrim Church*, Groves, Chapman, Neatby, *Chief Men*, Henry's *Method for Prayer*, Alexander, Watts, Jay, Murray's *Humility* and *Ministry of Intercession*, Hurlbut's atlas | 71a7aa5 | books (`LIVES_GUTENBERG`, `OCR_BOOKS`, `read_ocr_text`) |
| modern | TGC Bible Commentary (66 books, whole and unchanged), TGC Concise Theology essays, Garland on Revelation, three Poythress books, 29 Third Millennium courses, MacDonald's OT Digest | 605e4bf | library (`server/tgc.py`, `server/garland.py`, `server/pbdigest.py`); books (`server/tgcessays.py`, `server/thirdmill.py`) |
| puritans | The rows the report found only at Monergism, from CCEL, Gutenberg and archive.org instead: 34 books (Charnock, Brooks, Goodwin, Flavel, Boston, Bunyan, Ryle, Spurgeon's *Lectures*, Warfield, Machen, M'Cheyne's *Remains*, Wesley, Whitefield, d'Aubigné…) and 10 commentaries (Bridges ×3, Leighton, Hodge on 2 Corinthians, A. Bonar ×2, Plumer, Fairbairn on Ezekiel, J. A. Alexander on Acts) | 01110ba | books (`server/classic_books.py`); library (`server/classic_commentaries.py`) |
| wiring | SIL out of At a glance until picked; Manser named, a topic's definition shown; the new commentaries dated; every writer placed (the batch's one catalog commit) | with this record | `VerseGlance`, `TopicGuide`, `TopicPage`, `EveryWork`; `server/catalog.py` |
| sermonindex | 547 SermonIndex sermons as sermon items: William MacDonald 474, H. A. Ironside 26, M'Cheyne 47 | queued | `sermonindex.sqlite3` (`server/sermonindex.py`), `Sermons.book(of:)` |
| plans | Five Day Bible Reading Schedule, Horner's ten lists, an unreached people group a day (Joshua Project's CSV, credited) at the foot of Pray for | queued | `server/fiveday.py`, `server/joshua.py`, `Daily.fiveDayDays`, `Daily.hornerLists` |
| wordcard | MACULA semantic frames and Septuagint equivalents, NT conditionals, speaker data on the word card | building | |

## Couldn't be added, and why

Permission (each is a question for the author in the decisions file, with a draft email):

| Row | Why |
|---|---|
| Monergism's files | Its terms bar reposting in "apps" and its 2026 editions bar any "database, retrieval system … or application". The puritans lane found most rows elsewhere; still missing: Pink's *Attributes of God*, Ryle's *Thoughts for Young Men* and *Duties of Parents*, Winslow's *No Condemnation* and *Morning Thoughts*, Lawson on Proverbs (vol. 1), Durham |
| L. M. Grant (STEM) | Some pages carry their own "All Rights Reserved" (Believer's Bookshelf), which outranks STEM's general statement (the first plan's rule) |
| Constable, S. Lewis Johnson, Gooding, *Solid Joys*, Carson's *For the Love of God*, New City Catechism, Hymnary.org's API, bible.org, Sing Psalms, the MLJ Trust's text | Each forbids storage or duplication, or states no terms |
| Chambers, *My Utmost* | The publisher says all his books are still in copyright; no source states its rights |
| Thru the Bible (McGee) | The PDFs now sit behind a sign-in; the site bars automated copying |
| Bridgeway, the World Factbook snapshot | A sign-up only he can make |
| Piper's free books | desiringgod.org refuses scripts (a Cloudflare challenge); he can download the EPUB himself |
| Poythress's *Returning King*, *God-Centered Biblical Interpretation*, *Symphonic Theology* | Each page: "No part of this book may be reproduced, stored in a retrieval system…" |
| 19 TGC Biblical Studies essays | No CC line, only the site's "All Rights Reserved" |
| Murray's *Abide in Christ* | The only scan is a 2013 edition, "Copyright 2013" |
| Lloyd-Jones's transcripts | The MLJ Trust says publishers own them |

Sources:

| Row | Why |
|---|---|
| Grace Gems | Says it rewrites "most of the materials", sometimes with AI, and quotes modern Bibles: nothing taken |
| Meyer, *Our Daily Homily* | Only volume II is text on CCEL |
| Manton vols. IX–XIX, XXI–XXII | Not on CCEL (his Psalm 119 stops at vol. VIII) |
| Bounds, *The Possibilities of Prayer* | Not on Gutenberg; only a later reprint scanned |
| Rossier's Haggai | 404 at STEM |
| 1803 *Method for Prayer*, 1800 Watts, Durham | OCR too garbled to read |
| H. Bonar's *Light and Truth*, Fairbairn's *Typology*, Poythress's other 35 PDFs, Groves's Bagdad journal | Downloaded, not read yet: each needs its own reader settings |
| translationWordsLinks | Downloaded; needs a word-card feature to show |

By decision: everything paid (the buy lists are the author's to decide), nothing AI-made (decision 71: STEPBible TIPNR's descriptions,
OpenBible's AI model and colourised Dalman photographs), and preached sermons as sermon items, never books (decision 195).

## Still to build (each its own lane)

- Pictures and time: Tissot's *Life of Christ*, an archaeology index (Wikipedia lists with Met and Commons pictures), a kings table in
  four dating schemes, Matson, Photochrom and Dalman photographs (originals), Cliopatria, Itiner-e, Pleiades, churchmaps.info.
- Audio: the Berean Standard Bible audio (CC0, 3.7 GB); MLJ Trust and Verse By Verse audio; Grace to You and Truth for Life sermons
  (whole, unedited, credited) as sermon items.
- ACAI and TIPNR people links; Theographic dates; translationWordsLinks.

## Notes for the next round

- OCR from public-domain scans is kept as the scan reads, the licence saying so; a reference that doesn't parse to a real verse isn't
  linked. A lost chapter heading puts that chapter's comments under the one before (Bonar on Leviticus, Fairbairn on Ezekiel).
- Lanes adding to `server/books.py` at once conflict only at the `NOTED` count in `tests/test_books.py` and the lists' ends; land one
  at a time and re-count.
- Keep `server/catalog.py` and `shared/library-traditions.json` out of content branches and do one catalog commit for a batch:
  `shared/` is an input of the apps, so each change there runs the full release gate.
- Downloads send a plain browser user agent (the downloader had named the app).
- The reference files grew: library.sqlite3 about 1.9 GB, books.sqlite3 about 390 MB (from 343 MB that morning); ReferenceSync sends
  both to the iPad.
