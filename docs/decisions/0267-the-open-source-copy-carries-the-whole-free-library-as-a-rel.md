# 267. The open-source copy carries the whole free library, as a release anyone can download (2026-12-15)

Status: In force. Area: Library and reference data. Follows decisions 250 and 252. Tools and data only, no app code.
Tests: `tests/test_public_edition.py`, `tests/test_public_book_edits.py`, `tests/test_fetch_library.py`.

Testers: the next TestFlight build carries the fuller library (175 books and Spurgeon's sermons; it had 77 books).

Trial: none (more to read in places that were already there)

The author, 2026-12-15: "it NEEDS to have the library and ALL the open source books allowed as part of it add that to it and then
release it".

**What was decided.** A work goes in when anyone may share it for free, not only when it may also be sold:

- writing in the public domain in the United States (published by 1930), unless whoever typed it up asks that it not be
  republished. CCEL, SermonIndex and Google's scans ask only that it not be sold: in, with that said on the work's line;
- works under an open licence, and now the Creative Commons non-commercial ones too.

Collections go in only as far as each part is shown to be free: Robertson's volumes of 1930 (Matthew to Acts), Darby's
Synopsis on the New Testament, the Numerical Bible without Ezekiel (1931), the hymns whose own line says public domain, the
creeds in an old translation, and of the fathers by verse only the excerpts found word for word in a free translation.
What later editors added to an old book comes out of the shared copy (`scripts/public_book_edits.py`): a professor's
notes in the Institutes, a pasted dictionary entry in Gurnall, a 1979 foreword, eight sermons translated in 1960, seven of
MacDonald's readings quoting others by permission, two passages of modern Bibles in the Expositor's Bible. The author's own
library keeps them. Two works came out: Vine's dictionary (Britain, 1940) and Hamilton Smith (wrote until 1943).

The files are too big for a repository, so they are attached to a release of the public one; `scripts/fetch_library.py` gets
them, each checked against a SHA-256 in the code. docs/library.md lists every work and its terms; MIT covers the code only.

**What was not chosen.** STEM Publishing's texts: the yes was for his app, and a public file can be reused by anyone.
Trusting a collection's label: Creeds.json and the fathers' database each call everything free and hold modern translations.
Git LFS: it bills by download. A separate library for TestFlight: one rule and one set of files is simpler to keep right.

**What it costs.** The public app grows from 1.9 to 2.5 GB. Nobody may sell the library as a whole. The licence reading is ours,
not a lawyer's; a work someone objects to comes out with one line in `OVERRIDES` and a new release.

**What would change it.** January 1 of each year, when another year's books become free in the United States: on 2027-01-01
those of 1931 (Robertson volume 4, Bounds's Weapon of Prayer, Broadbent's Pilgrim Church, the Numerical Bible on Ezekiel).
