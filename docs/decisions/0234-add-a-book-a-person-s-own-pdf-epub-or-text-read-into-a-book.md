# 234. Add a Book: a person's own PDF, EPUB or text read into a book in their study (2026-11-29)

Status: In force. Area: The Library and the books. Amends decisions 115 and 194 (the Library), and 47
and 131 (books in the reader) by adding books a person adds themselves. Lane own-books
(docs/lanes/own-books.md), reviewed by the ux-integrator and the data-safety reviewer (go with changes,
all taken; the branch reviewed again before landing). Tests: OwnBooksTests (reader, verse check, PDF
outline, EPUB, index, one book per file, every copy, archive, files beside it, restore and verified
restore, backups, ties, ops), OwnBooksUITests (iPad: add, open, Added by me), StudyExportTests' fixture,
`test_public_schema.py`, `test_catalog.py`, `test_native_export.py`.

The author, 2026-11-29, on the public edition, which can give out only freely licensed works: "if they
upload those same PDFs themselves within the app, build the mechanism so that it will be able to
actually put it in the right place really effectively for them." A file a person adds is their own
copy in their own study, so no licence stops it.

- **Add a Book…** in the Library's head (Mac, iPad), its Options (iPhone), the Study menu under Open a
  Book…, or a file dropped on the Library (Mac, iPad). PDF, EPUB or text, at most 100 MB.
- **Read once, on the device that adds it** (`OwnBookReader`): chapters from the PDF's outline, else its
  headings, else runs of 10 pages; running heads, page numbers and watermarks dropped; hyphens
  rejoined; every Scripture reference found (`References.scan`) and checked against the chapter's
  verses (`VerseCheck`). A check sheet shows what was found before Add. The result is what syncs, so
  every device shows the same pages and every note on the book finds its paragraph.
- **Where it lands:** the Books kind, Yours › **Added by me**, an "added by you" tag; a copy of a work
  already there is one of its editions. The book reader, citations (Books, Everything, At a glance,
  scopes) and search read it as a classic book (`Books` reads a per-device `ownbooks.sqlite3`).
- **Data:** `OwnBook` (pages) and `OwnBookFile` (the file) are synced and CloudKit-safe; the uid is
  `own-` plus the file's SHA-256 prefix (one book per file); Move to Trash and Restore act on every
  copy; nothing is deleted for good. The archive carries pages, never files; files are written once
  beside the archive and backups by checksum; an Export the person chooses carries them inline.
- **Claude** can rename, trash and restore (`ownBook`); it adds books to the library with
  `scripts/add_book.py`, which stays his way into the shared reference library (the deliberate
  exception in the pitch).
- **Left for later:** reading scanned PDFs (text recognition) and PDF Pages (the file's own pages).

What would change it: the author wanting Bibles or translations added the same way (open formats only), or
a different place for the command.
