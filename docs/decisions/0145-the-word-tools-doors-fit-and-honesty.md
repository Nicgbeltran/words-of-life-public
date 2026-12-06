# 145. The word tools' doors, fit and honesty (lane word) (2026-10-29)

Status: In force. Area: Reader and the text. Lane: docs/lanes/word.md (items W1-32, W1-13, W1-87,
W1-88, W1-30, W1-78, W1-94 of the next-wave list). Amends 94 and 108 (the word card), 100 (Compare
translations), 72 (clause referents), 124 (the word study's In this verse), 17 (original order's
chips) and 14 (commentaries' Greek).

The author marked all 91 remaining next-wave items Build on 2026-10-29 ("I want this done asap,
organize all parallel needed for it"); the run's decision 6 (big-pass DECISIONS.md) ships Compare
here and leaves two independent Bible tiles to W1-71. D4 holds: a tap on a word still opens its
card. Reviewed before code and on the branch by Claude's ux-integrator (Codex was out; the author
chose Claude for everything). Reads only: no model, op or study write.

- **Compare translations has a door (W1-32).** The selection's More menu says Compare translations
  (after the Greek or Hebrew item): Notes comes forward on Context › Translations, opened in
  Compare and scrolled to, on the iPhone too; a locked column compares its locked verses. The head
  says "Comparing N versions with NASB95" (or the page's Bible while it follows the page), counting
  only the versions shown; the menu is "Versions". At compact width each version's label sits over
  its words. Not on the word card: a tap makes no selection, and the comparison is the selection's.
- **The word card on the iPhone (W1-13).** 330 points on the Mac and the iPad, the window's width
  less a margin where narrower (set by the text view that shows it); the sentence's box is shorter
  on the iPhone so the card stays on the screen. Show beside the text is gone from the iPhone (it
  opened a desktop-sized column); Show in a Tab stays on the Mac and the iPad. The card shows the
  dictionary form beside the verse's form. The link chip (Linked, Probably, Possibly) is a button
  that says how the link was made; "Linked" now says it is a match by the English from open data,
  not Lockman's tagging. A word with nothing linked opens the sentence and says to tap its word
  there (or, with no sentence, to select the verse for More › Greek or Hebrew words…).
- **Clause referents say what the data says (W1-87).** A verb with no subject word: its form first
  ("its form says “we”"; a participle only "plural" or "singular"), then "MACULA links it to …";
  never "its subject is". The outline's "its subject:" is "MACULA links it to".
- **The right word lit (W1-88).** In this verse lights the NASB95 words nasb_align links to the
  word's place, so φιλέω at John 21:15 lights "I love", not the first "love"; first-match lighting
  stays the fallback (another Bible, no links for this text).
- **Search the Greek and Hebrew (W1-30).** The By book head keeps its height (All books always
  there, hidden while no book is chosen), so a tap doesn't land on the wrong book. The Try examples
  each find uses ("G25 aorist imperative in John" found none and became "G25 aorist in John"). The
  help says what the engine does: any form of a word finds it in all its forms; a parsing or a form
  tapped narrows it. The aligned context stays the NASB95 verse with each use's English marked.
- **Interlinear chips act as words (W1-78).** Original order's chips stay images, but a long press
  (or right-click) offers Word study, never Copy Image or Save to Camera Roll, and VoiceOver gets the
  word, its transliteration and gloss. Widths stay at most 6× the font: the page-widening reported
  didn't reproduce at 402 points.
- **Hebrew in commentaries is linked (W1-94).** Hebrew words in commentaries and books (Keil &
  Delitzsch) are marked and linked like Greek: by the note's verses' words, then the lexicon's
  dictionary forms, with points, morpheme marks and final letters folded and a spelling two words
  share left unlinked. The Hebrew lexicon holds dictionary forms only: its 120,574 forms took 469 ms
  to fold on an M5 Mac, too long for a first draw.

Tests: TilesModelTests (Compare translations), WordCardTests (the unlinked line), PlainGrammarTests
(`doer`, the implied-subject line), WordConcordanceTests (`lit`), OriginalSearchTests (the
examples), CommentGreekTests (Hebrew); TextComparisonUITests (Compare from More), WordCardUITests
(the chip's reason). What would change it: the author choosing another tap policy (D4), or the notes
rewrite giving the word card's sentence a place of its own.
