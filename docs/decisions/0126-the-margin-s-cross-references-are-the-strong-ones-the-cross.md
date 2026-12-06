# 126. The margin's cross references are the strong ones; the Cross refs tab keeps every one (2026-10-20)

Status: In force; amended by 178 (the strong ones name the commentary tab's folded band, not the margin). Area: Library and reference data. Shipped in 0.99.4 (125). Amends decision 105 (the margin's count was
every reference); builds on 110 (the Treasury beside OpenBible).

The author, 2026-10-20, with a screenshot of Romans 7 whose margin read "+44 more", "+23", "+48 more":
"This seems too high? the amount of cross references like +23 more really? Why is this the case?"
The count was every passage from OpenBible.info and the Treasury of Scripture Knowledge, Enhanced
together. Read from the installed `crossrefs.sqlite3`: Romans 7:4 had 47 (OpenBible 32, the TSKe 45,
30 in both), and 14 of the TSKe's were reciprocal (verses elsewhere that point back here, Song 7:2
"thy belly" among them); of Romans 7:7's 51, 25 were. 46% of the TSKe's 629,479 links are
reciprocal; two-thirds of OpenBible's 344,799 have 0–4 votes.

Offered: every link (as before); leave out the TSKe's reciprocal links and OpenBible's under 5 votes;
only links with 10+ votes; or no number at all. He leant to 10+ votes, then chose the second once he
saw what 10+ would cost: 22,864 of 30,553 verses (75%) would show no cross references, and Romans 7:7
would lose Exodus 20:17 (9 votes), the commandment the verse quotes, since the TSKe's own references
have no votes.

**The margin counts and names the strong ones** (`ReferenceData.strongVotes`, `strong: true` in
`GlossReading.library`): a passage is strong when OpenBible gives it 5 votes or more, or the TSKe lists
it under one of the verse's phrases (`tsk_refs.reciprocal = 0`). One is enough: a reciprocal link
with 5 votes stays, as does a phrase reference with 3. The order is unchanged (OpenBible's votes, then
the Treasury's own order). Across the Bible the average verse goes from 21.2 to 11.4, and 1,057 verses
show none; Romans 7:4 from 47 to 32 ("+29 more"), 7:5 from 38 to 26, 7:7 from 51 to 27.

**The Cross refs tab keeps every one**: its count, Strongest first and By phrase (where the TSKe's
reciprocal links sit under their own heading, as the book prints them) are unchanged, so a gloss's
"+29 more" opens a tab that can list more. The selection's Cross refs count in the study column is
the tab's, all of them.

What would change it: a margin that still reads too full (then the number, not the links, goes:
the fourth option offered), or the TSKe gaining votes.

Test: BackgroundAndTreasuryTests.testTheMarginNamesTheStrongOnesAndTheTabEveryOne (failed on the old
code first: the margin's totals were [28: 6, 29: 1], its labels Ps 23:1 and Gen 42:36 too).
