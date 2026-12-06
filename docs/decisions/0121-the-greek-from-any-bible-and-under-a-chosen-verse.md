# 121. The Greek from any Bible on the page, and under a chosen verse (2026-10-19)

Status: In force. Area: Reader and the text. Shipped in 0.94.0.

The author, 2026-10-19, reading the NIV in a Bible tab on the Mac: "for macbook, when I click a word,
show the greek", then "if I highlight a verse, double fingers on track pad should give whole greek
for it underneath".

**A click (a tap on the iPad) on a word of any Bible on the page opens its word card**, not only
NASB95's (decision 94 kept it to NASB95 because its links, nasb_align.sqlite3, are made for NASB95's
words). Another Bible's word gets WordMatch's guess, as NASB95 does without the links file, each
match marked Possibly, and the label names the Bible ("Romans 7:5 · NIV"). Its sentence (decision
108) shows without English jumps: those are NASB95's words. The layout keeps the page's own verse
texts for clicks (`ChapterLayout.wordTexts`) apart from NASB95's (`verseTexts`), which the reverse
interlinear reads against NASB95's links and stays empty on another Bible's page.

**Greek Under**: right-click or two-finger click selected verses (the iPad's edit menu too) and the
menu's first item, Greek Under Verse N (Hebrew in the Old Testament), shows those verses' whole
original under them in its own order, as Original order shows every verse's; Hide … puts it away.
Only while the interlinear is off. It is this device's view for this run (`AppModel.greekUnder`, by
chapter), not the study: nothing syncs. Chosen over showing it on the click itself so a two-finger
click to copy doesn't add the Greek; it's one click from the menu.
