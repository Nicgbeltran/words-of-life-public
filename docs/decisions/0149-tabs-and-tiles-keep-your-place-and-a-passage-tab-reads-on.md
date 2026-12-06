# 149. Tabs and tiles keep your place, and a passage tab reads on (2026-10-29)

Status: In force. Area: Look, layout and first use. Lane: docs/lanes/tabs.md (built 2026-10-29 on
claude/wave-tabs, the books worker of the next-wave build run). Amends 118 (bands along the window's
edge, weighed and left out there, now a drop place) and 130 ("Not added: a Bible tab at another
passage": still not a Bible tab; the passage tab turns).

The author marked these items Build on 2026-10-29 ("I want this done asap"); D8 (reuse the look-up tab)
and 6b (two independent Bible tiles as well as Compare) were his picks, and his Build on W1-66
answered D20. Reviewed before code and on the branch by the ux-integrator (Claude).

- **The iPhone keeps its tab (W1-83).** Closing a book keeps the Bible tab; ‹ from Prayer or Memory
  goes back to Browse.
- **A closed tile's room goes to the Bible (W1-84)**, when the Bible's tile is beside it in its split;
  saved layouts read back keep their shares. A strip's + (right-click, or touch and hold) has Layouts.
- **Look-ups reuse their tab (W1-25).** A person, place, event, article, topic, journey, picture or
  word domain opened into a tile holding a look-up tab turns that tab into it, with Back to the one
  before; Keep This Tab (and Let the Next Look-up Use This Tab) in its menu, and a ⌘-click on the Mac,
  for a tab of its own. Pages he keeps are never reused; the word study's own tabs are as they were.
- **A tile along the window's whole side (W1-66).** A tab dropped on the band along the window's left,
  right or bottom side, where more than one tile touches it, makes a tile along that side, previewed
  and refused with its reason when the tiles wouldn't fit.
- **A passage tab reads on (W1-71).** Its ‹ › turn its chapter (Go's keys and ⌘K stay with the Bible),
  its Bible menu sets its own Bible, kept in it; a Bible tab's Open Chapter in a New Tile opens the
  chapter being read as one in a tile of its own. Reading only: the Pen, marks and notes stay on the
  one Bible, whose tabs still share one tile.

Tests: TabsLaneTests (four failed on main e8332aa first), TileDropTests, TileDropUITests.
