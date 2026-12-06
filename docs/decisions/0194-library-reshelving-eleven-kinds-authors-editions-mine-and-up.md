# 194. Library reshelving: eleven kinds, authors, editions, Mine and Up next (2026-11-05)

Status: In force. Area: Library and books. Amends 115 (one catalog, nine kinds) and 129 (About).
Lane reshelving (docs/lanes/reshelving.md). Tests: CatalogKindsTests, CatalogAttachedNotesTests,
UpNextTests, UpNextOpsTests, CitationsTests, SubjectsTests, LibraryTabTests; `test_catalog.py`,
`test_citations.py`, `test_native_export.py`.

The author, 2026-11-05: "I think in general the issue is how poorly organized the entire library is"; the
organization "does not seem uniform or optimal to go and do deep research". He approved the design page
(Library Reshelving) and decided: Up next yes; biographies and letters their own kind; his own writing
first in Everything and Works About It.

- **What it is: eleven kinds, one each.** Bibles, Study Bibles, Commentaries, Reference, Books, Lives and
  letters, Sermons, Devotionals, Confessions, Hymns, Mine. A kind says what a work is, never what it's
  about (About) or who wrote it (When and who). `shared/library-kinds.json` moves the works their source
  files wrongly (Edwards', Wesley's, Whitefield's, Moody's and A. G. Brown's sermons; Olney, Watts and
  Kelly's hymns; Faith's Checkbook, One Day at a Time, The Songs of Jesus, God's Wisdom; Müller's lives;
  the fathers by verse to Commentaries). The classic books' groups ("Brethren writers", "The Christian
  life"…) are no longer shown: they mixed a tradition, subjects and a kind. "Daily readings" was the
  design's name for Devotionals; it clashed with reading plans' and Today's daily readings.
- **One spelling of each author.** The kinds file's `names` turn a vault folder's surname into the full
  name ("Keller" → Timothy Keller) and `authors` fix a work's own; Authors… (the Author chip at narrow
  widths) lists every writer, and one chosen shows their works in rows by kind. Surname matching stays
  for traditions (server/catalog.py writes that file from short names).
- **One row per work, with Editions.** His vault's copy of a classic book, Faith's Checkbook as book and
  devotional, and Robertson's Harmony as book and Bible are one work; its menu's Editions opens each, and
  the work opens the copy he has written in (notes on it or attached to it, resolved), else the one read
  last. Nothing moves between copies.
- **Mine.** His own writing in the vault (research, lessons, topic hubs, reference, verse notes, step
  studies) is a kind, each document a work opening its page, with Search Your Vault… (the vault browser:
  words, meaning, Import). The From my vault switch is gone: its books and sermons are the In my vault
  filter, and ⇧⌘O opens the vault browser. "Your study notes" is now Mine wherever it showed.
- **Up next**, a synced list under Yours: Add to / Remove from Up Next in a work's menu. One
  `UpNextEntry` per device per work, written only by its device; the highest generation wins and a tie
  favours on; never deleted; Finished takes a work off, opening it doesn't. Claude's op `upNext`; the
  archive's `up_next` (one row per work and device; the web restore ignores it); `wol upnext`.
- **Research reaches every kind.** Everything puts Mine first, his vault's books with the books and his
  vault's sermons with the sermons (`wol cited` agrees); Works About It shows the works on a subject in
  rows by kind, his writing first (each document by its own subjects); Inside the books searches his
  vault's books too, in the Library and in Search.

What would change it: a kind that holds works of two forms, or the author naming a shelf he misses.
