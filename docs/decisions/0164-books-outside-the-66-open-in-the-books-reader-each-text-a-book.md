# 164. Books outside the 66 open in the books' reader, each text a book of its own (2026-10-29)

Status: In force once landed (number to be checked by the merger). Area: Library and reference
data, the books' reader. Lane: docs/lanes/notes-outside-the-66.md (item W1-63 of the next-wave
list; approved by the author 2026-10-29, DECISIONS.md entry 11: the books' reader, side by side
through tiles, all the texts). Amends 73 (the books outside the 66, read only until now) and 47
(the books' reader gains a fifth kind).

- **A fifth kind of book** (`Reading.Kind.otherBook`, resource prefix `other`): each book outside
  the 66 in each text that has it is a book of its own, its id the text's source id and the book's
  (`other:DRA/TOB`, the Douay's Tobit; `other:KJVA/SIR`, the KJV's Sirach). Every text the
  library has for it: the KJV's Apocrypha, the Douay–Rheims, the Vulgate, Brenton's Septuagint in
  English, in Greek and updated. It opens as a book tab in the books' reader, so notes,
  highlights, the Pen, margin, Make room, the reading place, Finished and search in the book come
  with the reader, as for a commentary. It never follows the Bible (it is on no passage of it).
- **A chapter a page, a paragraph a verse.** Paragraph n is verse n at the KJV Apocrypha's
  numbering, the numbering the library puts every text at; a verse a text lacks is an empty
  paragraph ("Not in this text"), so the numbers never slip. The verse's number, the text's own
  number where it differs ("[2a]", "[Daniel 13:1]") and any heading are drawn before the words,
  never part of them (`Reading.Paragraph.Kind.verse`). An anchor's `book` is the book's id,
  `chapter` the chapter, `start`/`end` the verses, offsets in that text's words. Its place reads
  like a verse: "Tobit 3:2 · Douay" (`Reading.describe`, server/booknotes.py).
- **Sirach's prologue** (verse 0 in the library) is a page of its own before chapter 1, key
  `SIR.prologue`, page 1, its paragraphs counted as a book's. No anchor says chapter or verse 0,
  which the archive and every anchor check refuse. Words before a later chapter's verse 1 (Sirach
  51's superscription) head that verse.
- **Its fingerprint** is over the page's (KJV Apocrypha number, words) pairs, so a library rebuild
  that moves words to other numbers changes it. The prologue covers every drawn paragraph,
  including its heading, whose removal shifts the paragraphs. A note finds its words again by
  quote, or waits (`Reading.locate`), and never lands on other words.
- **Side by side is two book tabs in tiles**: open one text, then another’s Open in a New Tile,
  or drag its tab, or the Two Books Side by Side starting point. The side-by-side columns page
  (`OtherBookPage`) is retired; a tab saved on it opens the list.
- **The list stays**: Books outside the 66 lists each book with its canons and its texts; the book's
  name opens it in the KJV's Apocrypha (Brenton's English where the KJV hasn't it), a text's name in
  that text.
- **One name**: "Books outside the 66" for the page, its tab and the menus (Study › Books Outside
  the 66…, the Bible menu's), which said "Apocrypha and Other Books" before.
- **Kept apart from the Bible**: the Bible's readers filter `resource == "NASB95"`, so none takes
  Tobit 3 for a chapter; the archive carries the notes, highlights and ink in `book_study` (the
  existing `contains(":")` routing); `NoteAttachments.check` takes every reader kind. No new model or
  attribute, no migration: new rows use existing attributes, and an older build reads such a
  resource as a book it doesn't have.
