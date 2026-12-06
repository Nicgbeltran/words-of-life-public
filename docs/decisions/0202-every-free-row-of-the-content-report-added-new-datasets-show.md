# 202. Every free row of the content report added; new datasets shown properly (2026-11-21)

Status: In force. Area: Library and reference data. Extends 64 and 67–74 (the content plan's lanes), 129 (library subjects), 194
(reshelving) and 195 (sermon items: preached sermons stay sermon items, never books).
Lanes content-add-all (docs/lanes/content-add-all.md) and content-wiring (docs/lanes/content-wiring.md). Tests: test_books.py,
test_content_stem_second.py, test_content_modern.py, test_content_datasets.py, test_classic_books.py, test_classic_commentaries.py,
test_catalog.py; VerseGlance, TopicGuide and EveryWork tests named in docs/code-map.md.

The author, 2026-11-21: "download ALL the suggested things into word of life for content. I will decide on paid". The suggestions are the
research report `.local/research/reports/Library content to add next.md` (not in Git). Every row whose permission was clear when re-read at
its source that day was added; everything else is listed for him in `.local/research/content-add-all-decisions.md` (not in Git) with a draft
permission email each, and the paid works are his to buy.

What came in (reference data, rebuilt from the downloads; nothing in the study changed):

- **His own copy**: Sproul's *Everyone's a Theologian* (`PERSONAL_BOOKS`, out of Git like Piper's *Think*).
- **Brethren** (STEM Publishing's personal-study statement): Rossier and Dennett as commentaries; 18 short books; Knight's church history;
  Darby's 1,030 letters. L. M. Grant stays out: some of his pages carry their own "All Rights Reserved", which outranks STEM's general
  statement (the content plan's rule).
- **Puritans, prayer, lives and history** (CCEL, Gutenberg through its mirror, archive.org public-domain scans, Gutenberg Australia): about
  80 books and 10 classic commentaries, among them Manton, Bounds, Watson, Charnock, Brooks, Goodwin, Bridges, Leighton, Henry's *Method
  for Prayer*, the missionary lives and the Brethren pioneers. Nothing from Monergism (its terms bar apps) or Grace Gems (it rewrites its
  texts, sometimes with AI). OCR is kept as the scan reads and each licence says so.
- **Modern, given away with permission**: the TGC Bible Commentary on all 66 books (whole and unchanged), TGC's Concise Theology essays
  (CC BY-SA), Garland on Revelation, three Poythress books (personal use, out of Git), 29 Third Millennium courses, MacDonald's OT Digest.
- **Datasets** (CC BY-SA): Biblica Study Notes (Study Bibles), SIL Open Translator's Notes, Manser's Dictionary of Bible Themes as flat
  topics beside Nave's and Torrey's (never subjects).

Shown properly (content-wiring): SIL's notes stay out of At a glance until picked (they are full of Greek; the author asked for cross
references over Greek); Manser's themes are named in the Topic Guide and a topic's definition shows at the top of its page; the new
commentaries carry their dates in Every work. Every new writer and commentary has its tradition (server/catalog.py,
shared/library-traditions.json), and the new lives are in the Lives and letters kind.

Downloads now send a plain browser user agent: the project's downloader had named the app in every request.

What would change it: a permission answer from Monergism, Constable, Gooding's publisher and the others in the decisions file; a clean
source for a row listed as missing.
