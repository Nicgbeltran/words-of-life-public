# 161. A Key word highlight style marks the word a verse turns on (lane my-key-word) (2026-10-29)

Status: In force. Area: Reader and margin glosses. Lane: docs/lanes/my-key-word.md (item W2-09 of the
next-wave list). Amends D21 (pivot words deferred). Number taken on the branch; the merger renumbers it as
needed.

The author, 2026-10-29 (DECISIONS.md entry 11): build it as a highlight style with no new model, named "Key
word" and "Your key word". Reviewed before code by Claude's ux-integrator and data-safety-reviewer, which
led away from a second annotation store (a `KeyWordChoice` model).

- **The style.** Styles › Emphasis markup › Key word (`keyword` in shared/highlight-styles.json, drawn as an
  underline, gold by default) is an ordinary `Mark`: versions, Undo, removal, filing, the archive, `wol` and
  Claude's `highlight` op come with it, and the web restore knows the style from the same catalog.
- **One word of one verse.** On anything else (a phrase, verses, a book's page) it's refused, saying "A key
  word is one word of one verse in the Bible: select just that word." (`StudyActions.isOneWord`).
- **In the margin.** Its Greek or Hebrew word, found behind the English as every highlight's is
  (`GlossReading.words`, the word card's alignment), is the verse's gloss, named "Your key word" (a key
  beside it, in its tip and for VoiceOver), and the library's key word for that verse gives way to it. It
  shows whether or not Reader options › Key word of each verse is on, since it's his. The newest of two on
  one verse shows; both are kept. Where no original word is found behind the English, the mark stays an
  underline and the margin shows nothing new.
- **Known limit.** The glosses show only where the page has room for them (the Mac, a wide iPad); on the
  iPhone the word is underlined. A 0.111 build draws the mark with an unknown style as a plain highlight.
