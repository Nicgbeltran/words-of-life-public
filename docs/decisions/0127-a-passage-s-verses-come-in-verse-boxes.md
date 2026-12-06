# 127. A passage's verses come in verse boxes (2026-10-20)

Status: In force; amended by 128 (numbered verses from before are drawn as verse boxes too). Area: Notes, ink and writing. Shipped in 0.99.5. Amends decision 82 (a verse added
to a handwritten note as a plain black box) and decision 109's Cards bullet; 109's layout stands.

The author, 2026-10-20: "right now when adding verses to sermons, they are just undifferentiated black
text." He compared four looks for Romans 8:1–4 on a sermon page (the Design canvas "Sermon Verse
Styles": now, A printed page, B verse card, C quiet quotation) and chose B: "build out B". Lane
sermon-verse-cards (docs/lanes/sermon-verse-cards.md).
- **A verse box.** Each verse of a passage put on a handwritten page (Add to note on a handwritten
  note, Write by hand on verses, Claude's `addToPage`, a passage from another Bible's page) is its own
  box as before (decision 109: 580 wide, number in the margin, 48 between, one reference under the
  last, 14 points), now on a verse card's paper and edge (`VerseCards.paper` `#fbf6ea`,
  `VerseCards.edge` `#dccba6`, outline 1.5, corners 10), its words in Classic (Palatino) in ink.
  The paper and edge are stored as the box's Textbox Style (fields the format already has), so a
  build before this shows them as any styled box, and None in the Object Menu makes a plain verse.
- **The number and the reference in the card's label brown** (`VerseCards.labelInk`, `#8a5a22`, dark
  `#d8b37a`), the reference in the card label's face (Helvetica Neue Medium, 0.8 of the words' size)
  on the line it already had. Drawn by `DrawingTexts.draw` for a box that still has the look
  (`VerseBoxLook.isVerseBox` in `Model/PagePassage.swift`); the reference is only the last paragraph,
  and only when it reads as one (`PagePassage.isReference`).
- **Dark paper:** the card's own dark paper and edge (`#2b2721`, `#5b5141`), for a verse box and for
  any box whose fill or outline is that paper or edge (a style copied by Save as Default, a shadow
  added: `DrawingTexts.boxShade`, Codex round 1).
- **Not a verse card.** Turn Pasted Verses into Cards no longer offers or counts a verse box
  (`VerseCards.cardable`): it carded only a passage's last box. Pasted quotes and verses from before
  still card. The glossary keeps the names apart: verse box, verse card.
- **Pages written before are unchanged**, drawn and stored as they were: restyling them would have
  put paper over ink on a front box and left None unable to give a plain verse back (the
  integrator's and Codex's plan reviews). Quotations (a book's words, words pasted from another
  Bible) keep decision 82's black box.
- Charter, the reader's face, was the mockup's; Palatino was taken so the format, the archive and
  server/drawings.py's width tables need no new font.
- Checks: `VerseBoxLookTests` (7, failing with the look switched off and, for the dark-paper case,
  without `boxShade`), `VersesOnPageTests` and `VerseCardsTests` as before with the verse box checked;
  Mac window off-screen (`drawing-window.png`), iPad Air 13-inch simulator (Write by hand on Romans
  8:1–3 beside the chapter; Add to note of 8:4 onto the open page, lasso-chosen). Not seen: dark
  paper on a device (the render test covers it), a real Pencil writing beside the boxes.
