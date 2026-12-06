# 124. The word study as a learning tool: what it means here first (2026-10-19)

Status: In force. Area: Look, layout and first use. Supersedes decision 61's "overview" order (the
lemma-first header and the two columns).

The author, 2026-10-19: "rn the original language feature has BIG problem in what it shows. I don't know
these languages at all. my goal when I click a word is primarily to answer: what does it mean? What is
it trying to convey? … I really need it to be built as a learning tool." Lane word-study-learner
(docs/lanes/word-study-learner.md; research: `.local/research/reports/Word study as a learning
tool.md`). He approved the mockups: "Yes, build the word study remake as in the mockups."

**One column, in the order beginners' tools and the method books share** (STEP, Pleco, LingQ,
BibleProject; Duvall & Hays, Mounce, Ward, Carson): the Bible's word here, large, the Greek or Hebrew
under it with Say it (the system voice, only when installed, only when tapped); **Means here** (the
UBS meaning whose verses include this one, in the dictionary's words; "It can mean" when it doesn't
say; "Possibly means here" on the word card for a guessed link); **What it's getting at** (a
Translation Words article's opening, only from a checked table); **In this verse** (the verse in the
Bible counted, the word's form in plain words from `PlainGrammar`, Grammar terms opening the parsing
and its articles, Vincent's and Robertson's notes on the word here); Careful lines (the aorist, one
meaning per verse, a source arguing from a word's parts), kept until Got it; the renderings ring
(decision 122) with the word in the other Bibles here and a slice's verses under it; **What else it
can mean**; **Where else it's used** (a few verses of the meaning here, Every use (N) whole, his
notes visible); **Words like it** (the meaning group's most used, the domain page for all); **Go
deeper**, folded: What the sources say without what shows above, forms, books, the clause and Codes
(it was "Grammar, codes and counts"). The word card leads with Means here and the form in plain words,
without the Strong's number.

**Nothing is generated.** Every meaning is a named source's words; `PlainGrammar`'s sentences are
fixed wording after STEPBible's open lines (CC BY), claiming no more than the form says (no "once for
all" aorist, the optative as wish or possibility, the nominative as subject or what it is said to be,
plural in form, the Hebrew perfect as action or state, no stem claims for Piel and Hiphil). **A
Translation Words article shows only from `WordArticles.swift`** (scripts/word_articles.py): proposed
for each word used 20+ times whose usual meaning one title names, then read four times against the
UBS meaning (the last two for articles that explain less than the meaning covers), 540 of 775 kept;
shown only where the one meaning here is the checked one (its UBS entry and number), the article
picked by title and opening. Titles matched by rule alone gave wrong articles (Codex reviews 1–6).

Tests: PlainGrammarTests, WordMeaningTests (with a made-up library through `WordMeaning.gettingAt` and
`GettingAtCache`), WordStudyUITests (in the gate's hooks classes), WordCardUITests, GreekSentenceUITests.
What would change it: a checked sense-to-article source covering more words (or the author preferring no
article over a partial one); "My words" (words studied, seen-before marks, review in Memory) is a later
lane.
