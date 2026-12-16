# 158. Photos on the handwritten page (2026-10-29)

Status: In force. Area: Notes, ink and writing. Lane: docs/lanes/page-photos.md. Shipped in
0.115.0. Amended by 261: a tapped photo has corner, side and Rotate handles in place of its two pills.

The author, 2026-10-29: "add as an option for writing the ability to take photos and add them onto the
note/access my library and add to it. Also be able to access my files and add."

- **Add Photo** sits right after Paste on the drawing box's three toolbars (the wide row, the
  two-row toolbar and the pens over the page), on note pages and sermon pages, Mac, iPad and
  iPhone. Its menu: **Take Photo** (iPad and iPhone with a camera; never on the Mac), **Choose
  from Photos** (up to 10) and **Choose File…** (pictures only: a PDF handout stays a sermon's
  outline, decision of the newcomer walkthrough's idea 32). A photo goes down where the page
  shows (the Mac: under everything), chosen, with the paste's banner and Continue writing.
- **A photo is a text box with `photo` set** (`DrawingData.Text.photo`, a `PagePhoto` uid), so it
  moves, resizes keeping its shape, turns, locks, goes Front or Back, copies and undoes through the
  text box's own code. Its words are empty; search, mark reading and the drawing's words skip it;
  typing never starts in it. The Object Menu hides word styles and Edit Text and says Lock/Unlock.
- **The bytes are kept once** in a synced `PagePhoto` (external storage, a CloudKit asset), never
  inside the drawing (each Save is a new Drawing). Downscaled to 2400 px, JPEG (PNG with
  transparency), at most 10 MB; the same photo again is the same record. Never deleted: taking a
  photo off the page is a new version of the page.
- **The archive** carries `page_photos` (base64, written on the export's worker), registered for
  the verified restore and imported before drawings; `server/drawings.py` accepts the `photo` key
  in the same order, byte for byte. A photo whose file is missing beside the store draws as
  "Photo coming from iCloud" and stops the export, as a drawing's does (DrawingFiles).
- **Every device must run 0.115.0 before photos are used**: an older build drops a photo's box
  when it saves a page it opened (the earlier version keeps it) and can't export such a page.

What would change it: notes-rewrite lane N2's pieces, which carry photo boxes unchanged. Tests:
PagePhotosTests (16), `test_drawings.py` test_photo_box; iPad simulator and Mac debug-copy checks
(docs/lanes/page-photos.md › Review).
