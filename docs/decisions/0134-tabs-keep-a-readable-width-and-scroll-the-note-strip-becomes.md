# 134. Tabs keep a readable width and scroll; the note strip becomes the Writing into bar (2026-10-24)

Status: In force. Area: Look, layout and first use. Lane: docs/lanes/tidy-strips.md (S4 of the
2026-10-24 sermon fixes). Shipped in 0.104.0. Amends 95 (the note strip's shape and its 440-point
rule), 115 (the iPad's tab count) and 118 (the strips).

The author, 2026-10-23, after writing sermon notes on the iPad with three tiles: "Look how messy the
multiple tabs are on ipad, I can't scroll through them it just looks bad", and of the note strip at
the page's right edge: "On the far right, what is happening?? The numbers."

- **Tabs keep a readable width and scroll.** A tile's tabs are never narrower than 112 points on
  the iPad (96 on the Mac), the front one 168 (128) unless the strip is narrower still; tabs that
  fit share the strip as before (up to 210 for a Bible, 260 for another); tabs that don't scroll
  sideways, whatever their number (until now up to eight shared any width, shrinking to an icon,
  and only a ninth scrolled). The front tab is scrolled into view, whole, when the strip appears,
  when another comes to the front, when a tab comes or goes and when the strip's room changes. It
  is all worked out from the tile's width as the tiles give it (`StripRoom`, Model/StripRoom.swift),
  never from a size measured. With three tiles most strips scroll, so a sideways drag on a tab
  scrolls its strip and only a drag that starts downward lifts the tab (decision 118's rule).
- **Fewer controls per strip.** Hide Other Tiles (⤢) shows on the active tile's strip only; other
  strips end in + alone. The iPad's tab count on each strip is gone: Show All Tabs is in every
  tab's menu and in View (the iPhone keeps its count). The writing-into pill takes what the front
  tab leaves, up to 200 points, and shows its icon alone under 110. The tip on dragging tabs shows
  only where the strip has room for it.
- **The note strip is the Writing into bar.** While a note is written into, one line at the top
  of the Bible's page, under the sermon bar, says "Writing into" and the note's title, with its
  passage when the note isn't on the chapter in view; a tap opens the note's page or makes it
  smaller, holding it (its chevron, a right-click) gives Open note, Write into another note on this
  chapter and Stop writing into it. It shows at every page width on the Mac and the iPad (it takes
  no width; the 440-point rule is gone, and the facing page no longer reserves 44 points for it).
  Gone: the column at the page's right edge, the chapter's other notes as verse-number tabs, the
  title running down it and the count of verses (VoiceOver still reads the count). Nothing shows
  while no note is written into.
- **"Start a note from these marks" is gone from the Mac and the iPad page** (objects.md way 21):
  as a row it would push the chapter down at his first loose highlight, and a highlight joins a
  note through Add note or Attach. The iPhone's chip keeps Start a note.
- Where ink, highlights and margin writing go, and how writing into starts and stops, are
  unchanged; the notes rewrite still retires the bar, Writing into and the facing page.
- Two of these retire things he used (the tab count, the Start offer). The author kept both removed
  (2026-10-24: "Keep the iPad's tab count and “Start a note from these marks” removed, as S4 left
  them").

Proof: StripRoomTests (Mac logic: no tab under its least, the front never wider than its strip,
scrolling exactly when the tabs don't fit, every part of the strip inside its width);
TidyStripsUITests (iPad, Release, 1 MB stack, 13- and 11-inch, landscape and upright: three tiles
of four or five tabs and a strip of nine, every tab readable, the front whole and in view, a tab
past the end reached by a swipe; in the release gate); NoteLayerUITests (the bar reads across at
the page's top, no verse-number tabs, no Start offer). Each failed on the old code: a tab 41 points
wide, the nine-tab strip's front tab off-screen at x 1513, the Start offer, the strip 44 by 283.
