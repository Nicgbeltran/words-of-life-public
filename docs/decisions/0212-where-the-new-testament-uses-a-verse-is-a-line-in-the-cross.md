# 212. Where the New Testament uses a verse is a line in the Cross refs band (2026-11-27)

Status: In force. Area: Reader and the text.

## What was decided

Lane `used-in-the-nt` (docs/lanes/used-in-the-nt.md). Where the New Testament uses an Old Testament verse is a line in the Cross refs band (decision 178), never a mark on the Bible page.

- **The line.** On an Old Testament verse the New Testament uses, the band's first line reads "Used in the New Testament: Matt 1:23 · Luke 1:27"; on a New Testament verse, "From the Old Testament: Isa 7:14". Each reference opens as the band's others do (decision 211): its preview first, with Show in a Tab in it.
  - Folded, the band stays one row: the line follows "Cross refs 7:14 · 79", then the strongest other cross reference when there's room. A reference is never in one band twice (`NTUsesLine.rest`). Where the row is too narrow (the iPad's slim tile) it falls back, by real width (`ViewThatFits`), to the uses under their heading, the uses alone, then the first use and how many more; the heading is still said aloud. Open, the Beale–Carson link follows the line when it fits one row and goes under it when it wraps, and no reference breaks across lines.
  - Open, the line (`NTUsesRow`) is the band's first row. The iPhone's Cross refs tab (`CrossRefsResearch`) has the same row above its list.
- **Beale–Carson.** On an Old Testament verse a "Beale–Carson" link opens the book `beale-carson-nt-use-of-ot` at the section that discusses that use (`openClassic`), a menu when there are several ("Beale–Carson on Matt 1:23", "… on Luke 1:27"). It never changes the commentary tab. A New Testament verse has no link: Every work's card and the commentary menu already reach Beale–Carson.
- **The data.** library.sqlite3 gets `nt_uses` (New Testament book and verse range, Old Testament book and verse range, source, section). 1,389 pairs come from Beale and Carson (`server/nt_use_of_ot.py` `uses`), each with its book section: a quotation's section gives the Old Testament text it cites most, plus up to two more cited at least twice and at least half as often; a section on a whole passage (Ephesians 4:17–5:20, which discusses each use as it comes) pairs each text with the New Testament verse cited beside it, never the whole passage, and leaves out a text cited beside none. A UBS pair inside a wider Beale–Carson one gives it UBS's verse. 179 come from UBS's Old/New Testament parallel sets that Beale and Carson don't have, so a library without the book still has the line. `wol parallels` and the MCP's `parallel_passages` print the pairs as their "Used in the New Testament" group.
- **Wording.** "Used in", never "Quoted in": neither source says which uses are quotations and which allusions.
- **Psalm titles.** STEPBible gives Hebrew Psalm 110:1 as English 110:0 (`Psa.110.0(110.1)`); `load_parallels` now opens verse 1, so Context › Parallels has Psalm 110:1's sets too.
- **Kept.** Context › Parallels (the Septuagint wording, the Gospels' and Kings–Chronicles' sets) and the word card's "Quoting Scripture" are unchanged.

## Why

The author studies by cross references first, and a verse has about 40 of them, with nothing saying which are the New Testament using it. Since 2026-11-27 the library holds Beale and Carson's commentary, which explains each use. The author, 2026-11-27: "go M5", then "Yes, build it". Decision 178 keeps markers off the verses, so the marks are a line in the band.

## Proof

- Swift: `NTUsesLineTests` (10 tests on made-up pairs: the fit of the folded row, ranges across chapters, one passage inside another); UI test `ColumnCrossRefsUITests.testWhereTheNewTestamentUsesTheVerseLeadsTheBand` (Isaiah 7:14: the line names Matt 1:23, the folded band shows it once, the Beale–Carson link opens the Matthew 1:23 section).
- Python: `tests/test_nt_use_of_ot.py` (`UsesTests`: one text, a composite, a passage's section, UBS's verse inside a wider pair, Psalm 110:1, merging without duplicates), `tests/test_library.py`, the whole suite (1,415 tests).
- Numbers on his copy: of the 198 New Testament passages Clear's MACULA quotation data marks "Quotation", 167 (84%) get a pair (156 from Beale and Carson, 70 from UBS). The 31 others mostly quote people, not Scripture ("Talitha kum", the sign on the cross); Matthew 2:23 has no single Old Testament source, and Beale and Carson discuss it only in their Matthew 2:19–23 overview.
- Review: a Claude correctness reviewer and the ux-integrator, both "land with changes", all applied.
- Seen: debug Mac snapshots of Isaiah 7:14, band open and folded; `ColumnCrossRefsUITests` on an iPad simulator, including the slim stacked tile, where the folded line falls back by real width (`ViewThatFits`, 0.163.0 (225)). Not seen: a real iPad or iPhone, beside the drawing box.
