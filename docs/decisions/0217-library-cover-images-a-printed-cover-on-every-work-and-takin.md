# 217. Library cover images: a printed cover on every work, and taking one is part of adding a book (2026-11-27)

Status: In force. Area: Library and books. Amends 115 (one catalog) and 194 (reshelving): a work's cover.
Lane library-covers (docs/lanes/library-covers.md). Tests: CoverImagesTests (6); `test_cover_images.py` (18),
`test_wave1.py` (`test_all_reference_db_writers_coordinate_via_ref_lock`).

The author, 2026-11-27: "as part of library, grab images for ALL as cover (simply look online if you dont have
one) and make this a routine part of adding books. You go online and get image for it."

- **What it is.** In Show as Covers each work shows its cover image: the printed cover at its own shape,
  fitted to the cover, standing at its foot at the leading edge, the reading line along its foot and its
  whole title on two lines under it on every device (the iPad and iPhone have no hover; a set sharing one image is
  told apart by it), the status row under that. The drawn label stays wherever no image was found, and always
  for Mine (his own writing) and single sermons (their titles tell them apart); a sermon source's card shows
  the source's image. The list view, Where you left off, tabs and Today are unchanged.
- **Where the images come from.** `python3 -m server.cover_images` on the Mac, one request at a time with a
  generic user agent: a hint's own image, his own copy first (the PDF's cover page, a scanned book's title
  page), then Open Library (title and author, or ISBN), archive.org's scan of a public-domain edition,
  Wikimedia Commons and Google Books. A result must match the title and the writer's surname or it is a miss,
  never a guess; a blank page or plain binding is a miss. One image for a set (a study Bible's notes, articles,
  charts and maps; a writer's collected papers show his portrait; an open dataset its publisher's mark).
  Nothing from his vault is searched by its own title: his vault's books and sermon sources only through a
  hint written by hand, and his church's and a friend's sermon cards keep their labels.
- **Where they live.** Downloads in `~/Downloads/Words of Life data/Covers/` with each one's source in
  `covers.json` (never in Git: many are copyrighted covers kept for his own use); `coverimages.sqlite3` in
  the data home (JPEGs at most 400 pixels tall, every work id and edition id → its image), sent to the iPad
  and iPhone by ReferenceSync; hints in `server/cover_image_hints.json` (metadata only, not in shared/, so a
  hint never runs the app gate). A changed hint fetches that work again; a hint outranks a picture found
  before it.
- **The routine.** `scripts/add_book.py` takes a new book's cover as it adds it (`--no-cover` skips), and
  the add-library-content skill has the cover step for every kind of content.
- **Speed.** Keys read on the catalog's worker; an image read and decoded on a worker only when its cover
  is drawn (LazyVGrid), kept like place photos (at most 150 decoded, by image, so a set decodes once).

What would change it: the author wanting images in the list rows or Where you left off, or a cover he'd rather
not see (a hint takes it out).

- **Where it stands at landing** (2026-11-27): 482 of the 560 works with a cover image have one (379 distinct
  pictures, 10 MB). The 78 left with their label are listed by `python3 -m server.cover_images missing`:
  mostly the Brethren writers' small booklets (Dennett, Grant, Rossier, Hole, Bellett), open datasets with no
  printed edition or no usable mark (OpenBible, Dodson, the SR and OEB texts, Natural Earth, BSB), reading
  plans, five confessions whose Commons portraits Wikimedia's image server refused for now (their hints are
  in; a later `fetch` takes them), and his church's and a friend's sermon cards (kept, by the privacy rule).
