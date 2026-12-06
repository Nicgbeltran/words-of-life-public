# 128. Numbered verses from before are drawn as verse boxes (2026-10-20)

Status: In force. Area: Notes, ink and writing. Shipped in 0.99.6. Amends decision 127 ("Pages
written before are unchanged") and its Cards bullet.

The author, 2026-10-20, after 0.99.5 put new verses in verse boxes: "go M2" (offered as "also draw
verses already on old pages as verse boxes"). Lane verse-boxes-old (docs/lanes/verse-boxes-old.md).
His study then held 37 numbered verse boxes from before (decision 109) and 29 single verses from
before verse numbers (decision 82), all black and plain, none in front, none a card, on 14 drawings.
- **A passage's numbered verse from before is drawn as a verse box** (`VerseBoxLook.isOld`): a box
  with `verseNumber`, black `#000000`, no fill, no outline colour or width, no shadow, not a card,
  in front or behind, takes the verse card's paper and edge, corners 10, and the number and the
  reference in label brown, on light and dark paper. Drawn, never stored: its font (Helvetica, as it
  was made), words, width and box stay, so no line moves.
- **The Object Menu shows what's drawn:** `TextStyle(t)` reports such a box with the verse box's
  paper, edge, corners and ink, so any change there stores the look. **None makes a numbered verse
  plain for good:** any menu change that leaves one with no fill and no outline puts an outline
  colour with no width on it (`VerseBoxLook.plainMark`, drawn nowhere, an existing field), so black
  words later don't bring the paper back (both plan reviews; Codex's branch review: Border Color ›
  None).
- **The Mac's lasso recolour** goes through the Object Menu's change (`TextChange.color`), as the
  iPad's always did, so a recoloured verse from before keeps its paper on both.
- **One card rule:** what's drawn as a verse box isn't offered as a verse card
  (`VerseCards.cardable`); made plain, it can be.
- **Single verses from before verse numbers stay as they were:** a box he typed or pasted with a
  reference under it looks exactly the same (Codex's plan review); they stay cardable quotes.
- Checks: `VerseBoxLookTests` (10, failing with the rules off, and the None-then-Border-Color case
  with the preset-only mark); the full Mac suite (1,899, 9 skipped); an off-screen render of an old
  page with a passage added now, light and dark. Not seen: an old page on the iPad or the Mac by
  hand (a scratch study can't hold a page from before 0.99.5).
