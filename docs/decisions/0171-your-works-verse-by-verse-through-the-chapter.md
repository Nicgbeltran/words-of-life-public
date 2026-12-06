# 171. Your works, verse by verse, through the chapter (2026-10-31)

Status: In force. Area: Look, layout and first use.

The author, 2026-10-31, from the iPad in sermon capture: "let me click multiple commentaries and see
verse by verse … it will mix all of them in the panel that looks like the one currently on the
bottom left." Lane Verse by verse (docs/lanes/verse-by-verse.md) adds **Verse by Verse**, a column
tab (`verse-by-verse`) that reads **Your works** (decision 137's one list, ticked and ordered in
Choose Your Works…) down the chapter: each verse's comments together under "Verse N", in his order,
each named with its work and drawn as a commentary tab's entry (Quote in note, Keep as clipping, the
verses selectable). A comment sits under the verse it starts on, once, with its own span; overviews
and comments on the chapter as a whole come last. Linked, the group whose comment covers the verse
being read stays at the top. While he has no works, his recent commentaries stand in, saying so; the
tab never opens a sheet by itself. Ways in: a commentary tab's **Verse by verse** chip (turns that
tab), the column's + menu, and Claude's `beside` op (`tab: verse-by-verse`).

Every work stays the one-verse view (cards, At a glance, Where they differ) and Compare the
any-two-works view; no second list of works (the ux-integrator: one list). What would change it: a
pick of works for this tab alone, or comments split at verse boundaries. Tests: VerseByVerseTests,
BesideTabsTests.testBesideOpOpensVerseByVerse; seen in the iPad simulator on 1 Peter 1.
