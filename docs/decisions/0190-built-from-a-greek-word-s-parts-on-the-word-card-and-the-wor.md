# 190. Built from: a Greek word's parts on the word card and the word study, checked as Parts fit or Memory aid only (2026-11-05)

Status: In force. Area: Look, layout and first use. Amends 124 (the word study as a learning tool:
its Careful line about parts). Lane word-parts (docs/lanes/word-parts.md). Tests: WordPartsTests,
WordMeaningTests, WordCardUITests (`testSincereShowsWhatItIsBuiltFrom`,
`testFerventlyShowsTwoStepsBackToStretchOut`), `tests/test_word_parts.py`.

The author, 2026-10-31, on 1 Peter 1:22's "sincere": "does it literally mean 'not hypocrite' in Greek?
If so, that's super nice, and I want to know more literal meanings", and whether "fervently" is from
"to stretch out"; then "I really want you to figure out if this is the best way for me to learn what
the meaning of the words is." Built 2026-11-05 ("Yes, build it"), the tags named Parts fit and Memory
aid only.

- **Built from**, under Means here on the word card (in a card, beside the text, the Word tab, the
  iPhone) and on the Word study page: a Greek word's parts in plain words ("ἀ- not + ὑποκρίνομαι to
  feign, pretend"), or one step back and the next ("ἐκτενής earnest, zealous ← ἐκτείνω to stretch
  out"). The parts wrap; each with an entry is a 44-point target on iOS that opens its own study (the
  card closes first; on the page it goes on the popup's Back stack through the `wol-word` link).
  Greek only: the brief Hebrew entries give no parts.
- **The data is the lexicon's, never guessed.** `server/word_parts.py` reads Abbott-Smith's
  derivation in STEPBible's TBESG (CC BY 4.0) into `word_parts` in `wordstudy.sqlite3`. A part's gloss
  is its own sense in Abbott-Smith (sense 1, or the bold sense before it), not one use of it in the
  NT (δίκη is "custom", not "condemnation"). A part is found by its spelling with its accents where
  they stand and its case (no look-alikes); the ἀ- is "not" only where the lexicon says so or the word
  is ἀ- on the word named; anything unclear gives no row.
- **A tag only where a word was checked**: `shared/word-parts-checked.json` (`word_parts_checked`),
  350 of the NT words used ten times or more (286 Parts fit, 64 Memory aid only), drafted from
  Abbott-Smith, Dodson and the Middle Liddell against the parts as shown and read through; a doubtful
  word has no tag. A tap on the tag shows why on every device.
- **One caution about parts, widened** (amends 124): the page's Careful line shows when a source
  argues from the word's parts (as before) or Built from shows parts not checked Parts fit; "A word's
  parts help you remember it; its use, not its parts, tells what it means."

No study model, op, archive or schema change: reference data only, and a `wordstudy.sqlite3` from
before this shows no row. Retires: decoding Abbott-Smith's shorthand ("(ά- neg., ὑποκρίνομαι)") to
find a word's parts, and the commentary-only trigger of the parts caution.
