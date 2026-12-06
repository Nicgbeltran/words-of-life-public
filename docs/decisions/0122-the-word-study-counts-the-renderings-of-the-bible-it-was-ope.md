# 122. The word study counts the renderings of the Bible it was opened from (2026-10-19)

Status: In force. Area: Reader and the text.

The author, 2026-10-19: "so bsb renderings are what happens for the languages rn. What are the best
resources to get … nasb, esv, niv or other renderings"; asked which to build, he picked NASB95 + ESV +
NIV. Lane renderings-by-bible (docs/lanes/renderings-by-bible.md).

**The word study's renderings ring counts the Bible it was opened from**: NASB95 by default, the ESV's
or the NIV's when the word was chosen on a page showing that Bible, the BSB's from a BSB page; any
other Bible, Search or the Library give NASB95. The Bible is captured when the study opens
(`WordAt.bible`, kept per word: `keepingBible`). A pill in the ring's heading shows another Bible's
counts for the same word without changing the page; Here, Every use's renderings and "By rendering"
follow it. The caption names the source and, for NASB95, the ESV and the NIV, how many of the word's
uses (every extended number under the bare one) are linked. "Not a word of its own" stays the BSB's
only: an unlinked word has no row.

**The counts come from `renderings.sqlite3`** (`python3 -m server.bible_renderings`, derived, about
60 MB, through ReferenceSync to the iPad): NASB95's from nasb_align.sqlite3 (decision 94) on verses
whose text the links were made for; the ESV's from Tyndale House's tags (STEPBible TTESV, CC BY-NC
4.0), counted as TTESV counts words (hyphens and possessives split), never shifted, a verse whose tags
mostly disagree left out (the library's ESV is the 2007 text, TTESV's 2011/2016; about 1% of verses),
a disagreeing tag kept only between two agreeing ones; the NIV's by decision 94's rules over the
library's NIV, one verse at a time (no model trained on any text). 60 random NIV links checked by hand:
90% right. The ESV's and NIV's links also feed the word card on those pages (`bibleLinks`), replacing
WordMatch's guess there (decision 121), so the card and the ring name the same original word.

ReferenceSync now leaves in the cloud a file this build doesn't read, so an older iPad doesn't fetch
the new file at every look. Tests: tests/test_bible_renderings.py, BibleRenderingsTests,
ReferenceSyncTests.testAFileThisBuildDoesntReadIsLeftInTheCloud. What would change it: Lockman's
tagged NASB95 (asked 2026-10-15) replaces nasb_align's links for NASB95's counts.

**Amended 2026-10-19, lane renderings-side-by-side: Side by side.** the author: "make it so that I can
choose … (up to 3 translations) I can see how its rendered side by side for different translations".
The line under the ring ("ESV here: steadfast love · NIV here: love") opens Side by side: chips for up
to three Bibles whose renderings are counted (the one the study was opened from always on, a fourth
refused), a column of each Bible's renderings with this verse's marked Here, and each verse's words in
the chosen Bibles under Where else it's used and Every use (no second list of uses), with "Only where
the English differs". Uses line up across Bibles by the original word's place; the BSB's nth use in a
verse is the verse's nth place. The open state and the chosen Bibles are this device's view settings
(`AppModel.viewDefaults`). `wol word --compare` gives Claude the same rows. Tests: BibleRenderingsTests,
tests/test_bible_renderings.py CompareTests, WordCardUITests.testSideBySideComparesUpToThreeBibles.
