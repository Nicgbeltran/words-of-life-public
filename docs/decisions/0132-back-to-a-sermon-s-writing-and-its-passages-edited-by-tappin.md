# 132. Back to a sermon's writing, and its passages edited by tapping the main one (2026-10-24)

Status: In force. Area: Sermons he heard. Lane: docs/lanes/sermon-passages.md (S3 of his
2026-10-23 sermon). Shipped in 0.103.0. Amends 57 (the box row's main chip: one tap now edits, not
goes there) and 55 (the sermon page's Write by hand and its Passage field).

The author, 2026-10-23, after writing "SW Bible study" on the iPad: "Write by hand SUCKED for opening
sermon. It took me to a new empty space", "How to reopen sermon??", and "I got the passage wrong
for sermon, make editing main passage easy by clicking into it and allow me to have multiple
passages in there as references".

- **What happened.** From the sidebar he opened the sermon's page, tapped his handwriting (it opened
  to read, in Your handwriting) and then Write by hand, the capture's one prominent button, which
  always starts a new page. The bar's Write did go back, but was named for starting and was dimmed
  for a sermon not dated today.
- **Back to writing, one name.** The bar over the chapter, the sermon page's head (its first
  action), and Back to Writing in "…" in the Sermon and Study menus and the iPhone's ⋯ open the
  drawing box on the capture page **written in last** (newest saved revision, not the last in
  order), that page's last drawing, as it was left; Write by hand while the capture has no
  handwriting. For the sermon you're in **whatever its day**. Never in place of a draft being
  accepted with words not yet saved (`open(_:)` keeps those too).
- **The plain Sermon tap (⌥⌘S)** goes back to the sermon you're in when it's dated today **or its
  capture was written in during the last four hours** (one that ran past midnight); otherwise it
  starts today's. End sermon vs × follows the same rule.
- **The sermon page's part button reads New handwritten page** ("By hand" where narrow). The sidebar's
  row and Sermons I heard keep opening the page (its head's Back to writing is one tap more): a
  window keeps its sermon across launches, so a row that wrote would open the box over Monday's study.
  The Study menu and the iPhone's ⋯ offer Back to Writing in the sermon you're in when ⌥⌘S would
  start today's.
- **The sermon's passages, edited by tapping the main one.** The drawing box row's main chip (a small
  pencil on it) opens the passage editor: type "1 Pet 1:13-21; Ex 12:3-8" (`;` or a new line between),
  each checked against the Bible as the Go to field checks one; **the first is the main passage, the
  rest are cited**. Under it each passage: a tap goes there (on the Mac its peek), the house makes it
  the main one, × takes it off. The same field is the sermon page's Passage row and the details
  popover's; a mistake is said under the field, never an alert. Passages cited lists the main passage
  first, with Make It the Main Passage in each row's menu. The pill over the chapter reads Main passage.
- **Nothing given to the sermon is lost.** A main passage replaced or cleared (×, an emptied field,
  Claude's `passage: none`) stays cited, first, unless it's cited already or he took it off the list.
  The change is checked whole before anything is saved, then saved once (all or nothing). Taking a
  cited passage off takes every live copy with that label (two devices may each have cited it).
- **Claude's `sermon` op** takes `passages` (a list, or "A; B"): the first main, the rest cited.
- Words: Taken off → Removed and Put back → Restore on the sermon page's lists, "from Sermons I heard".

Tests: SermonCaptureTests (`testEveryWayBackOpensTheCapturesHandwriting`,
`testBackToWritingGoesToThePageWrittenInLast`, `testTheFourHourRule`,
`testBackToWritingKeepsADraftsUnsavedWords`, `testBackToWritingOpensTheOpenPagesNewestDrawing`),
SermonPassagesTests, ClaudeOpsTests `testASermonsPassagesByOps`, all failing on 0.102.1 first;
SermonWayBackUITests on the iPad (in the gate's hooks queue). Would change if the author wants the
sidebar's row to write, or the four hours longer or shorter.
