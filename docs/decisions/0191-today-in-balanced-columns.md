# 191. Today in balanced columns (2026-11-05)

Status: In force. Area: Look, layout and first use. Amends 80 (Today's two columns). Tests:
TodayColumnBreaksTests, TodayColumnsTests; the `today-page-tile` render (DebugScene+Daily, 830 points).

The author, 2026-11-05, on the iPad with Today in a tile beside Every work: "Can you also do smart
resizing in it? If I have 2 tabs look at all the empty space that appears". Today stood in two
fixed columns: "Read today" (three cards) at the left and "Practise and think" (everything else) in
a 440-point column at the right, so the left column ran out early beside empty page and the right
one ran on, narrow.

- **Balanced columns (`TodayColumns`, a SwiftUI `Layout`).** The cards go in order, down the first
  column and on into the next; `TodayColumnBreaks` puts the breaks where the tallest column is
  shortest. One column below 720 points inside the margins, two from 720 (a tile, a portrait iPad
  window), three from 1150 (a full-screen iPad in landscape, a wide Mac window). Columns are equal
  widths. A card with nothing to show takes no gap.
- **Each title travels with the card under it**: "Read today" with the devotional, "Practise and
  think" with the study workflows and Memory, so a title never sits alone at a column's foot.
- The chips' jumps (Read, Pray, Review) still go to each card's measured top, wherever its column.
- A card that grows (Show all requests) can move the break, so later cards may change column.
- **Each card is placed as it was measured** (lane today-columns, 2026-11-10): its column's width and
  no height, so SwiftUI sizes it once and it fills its slot. Placing it at the measured height sized
  every changed card a second time, and a card offered exactly its own height came out a line short:
  the devotional's verse, the vault devotionals' verses and a request's heading in Pray for were cut
  with "…" above a blank band. Where each card sits is unchanged.

No model or op change. Retires: the fixed "Practise and think" column width
(`TodayPage.practiseWidth`) and the separate one-column stack.
