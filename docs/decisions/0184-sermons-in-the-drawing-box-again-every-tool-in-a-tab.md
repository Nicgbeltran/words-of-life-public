# 184. Sermons in the drawing box again, every tool, in a tab (2026-11-03)

The author, 2026-11-03: "I want ALL back I cannot believe you removed them what a horrible mistake." Then: "I like the old drawing box better. I do like the fact that the sermon is just a tab I can move around. That is nice."

(Amended 2026-12-05, decision 245: a leaf he writes on is its own tab too. One live box, parking that saves first, and "Undo doesn't survive parking" hold for a leaf's tab as for a sermon's.)

**Decision.** A sermon's handwriting is the drawing box, every tool of it, in the sermon's tab on the Mac and iPad (`TabPage.sermonScroll`, its saved name kept, `Views/SermonBoxTab.swift`, `Model/SermonBox.swift`), and full screen on the iPhone. Amends N4 (Way 3 in docs/notes-rewrite.md), decisions 181 and 182. The scroll is retired from sight: its views and writers stay compiled for one release, its recovery file's reader stays until no device can have one.

- Sermon goes straight to the page last written in (the four-hour rule), or a new sermon's first page; its menu, the reader's bar, Back to writing, New handwritten page and the templates' Start sermons with this are back.
- `drawing` is the box only while its tab is in front: behind another tab the page saves and the box parks (a failed save brings the tab back). Undo doesn't survive parking.
- Done closes the tab and stays in the sermon. End sermon ends it. Esc isn't Done in a tab, and the box's keys work only with its tile active.
- Go to cites only, as before N4. The Bible moves if it's in another tile; otherwise a peek, on the iPad too. No printed verse, no mark at that verse.
- A page is `(leaf, page)`. The sermon's leaf is made with its first writing. New Sermon reuses an untouched sermon dated today.
- Pages lists a sermon's pages, with Listen from This Page in place of the scroll's ▶︎ on each stretch; each page with no drop has its own moment.
- Leaf pages save 1.5 s after writing pauses, and the reader works its leaves out again when the box closes or goes behind, not per save. A rule: a save with `saving: false` relies on the last call's save; a fresh-context test holds it.

**Retired.** `SermonScrollView` in front of him, Sermon's Page in its head, the Today's / Another Sermon question, this morning's floating bar on the scroll (decision 182). Writing into stays retired (decision 1a); it isn't a pen tool.

See docs/lanes/sermon-box.md and docs/verification/sermon-box.md.
