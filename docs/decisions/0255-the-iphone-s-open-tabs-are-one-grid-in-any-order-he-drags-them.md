# 255. The iPhone's open tabs are one grid in any order he drags them into (2026-12-05)

Status: In force. Area: Look, layout and first use. Lane iphone-tabs-reorder (docs/lanes/iphone-tabs-reorder.md).
Amends decision 218 (the four fixed groups and their ‹ › buttons). Tests: `PhoneTabsDockTests`, the iPhone bar and
tab-card checks in tests/test_native_source.py.
Trial: review by 2027-01-05 (counter `phone.tabs.reorder`).

The author, 2026-11-28, on his iPhone: "in the open tabs let me drag + drop whatever order of tabs I want instead of it
being siloed like that", and "I don't know if 'bible' is best name since it will have all my tabs so I can have
bible, books, etc in there". On 2026-12-05 he chose to finish the branch as a quick lane.

- **One grid, any order.** The Tabs screen shows every open reading tab in one grid; touch and hold a card and drag
  it, and the pill strip, its menu and the left/right swipe follow that order. A tab opened later joins at the end.
  The order is the device's own view setting, like the open tabs, not study data.
- **What it retires:** decision 218's four groups (Bibles, Commentaries, Books, Sermons) with their headings, and
  the ‹ › buttons that moved a card only inside its group. Each card says its kind in a small pill, and one button
  (Sort Tabs by Kind) puts them back in the old order.
- **Without a drag:** each card has Move Up and Move Down actions for VoiceOver, Voice Control and Switch Control
  (the integrator's review, 2026-12-05: the retired buttons were the only other way).
- **The name is not this decision's.** The second bar tab is Reader, not Bible: the author's own word the same day
  ("rename it reader"), recorded as the amendment to decision 117 and carried here by merging its branch
  (`claude/reader-tab`). This branch first called the tab Read, the builder's pick; that was dropped for his word.
- **Counted:** `phone.tabs.reorder`, once for a drag or a move that leaves a new order. Sort Tabs by Kind is not
  counted.

Not seen: his iPhone, a real finger, VoiceOver spoken aloud, dark appearance.
