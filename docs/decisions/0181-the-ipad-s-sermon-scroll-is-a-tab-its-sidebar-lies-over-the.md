# 181. The iPad's sermon scroll is a tab, its sidebar lies over the tiles, and only a held tab lifts (2026-11-02)

Status: In force. Area: Look, layout and first use. Lane: [ipad-repair](../lanes/ipad-repair.md).
Amends [135](0135-the-whole-app-stands-beside-the-ipad-s-drawing-box.md)'s app around the writing (again true of the scroll), the notes rewrite's "Way 3" (full screen now only on the iPhone) and [179](0179-a-held-tab-rides-in-its-strip-and-settles-where-it-is-let-go.md) (a pull down no longer lifts).

The author, 2026-11-02, on 0.132.0: "the sermon button, when I click to write IS FULL SCREEN!!! why? It
should not be at all. It should be like before where it opened on the tab it was in", "tabs that
disappear and change randomly", and "I click the side button and suddenly close it again and the tabs
are all different".

- **The sermon scroll is a tab** on the Mac and the iPad, in the tile read in, the rest of the app
  around it. Its × is Done. A relaunch brings the tab back. The iPhone keeps its cover. Sermon now goes
  back to a scroll held today; last week's left open gives way to the usual choice.
- **A scroll behind another tab isn't writing.** The handwriting index and the reader's decorations
  pause only while it's in front.
- **The iPad's sidebar lies over the tiles** and goes when a row opens something: opening it never
  changes their room. The Mac's stands beside them.
- **Tabs stay where he put them.** A turn there and back (or the drawing box opening and closing) leaves
  each tile where it stood at its size, unless he moved a tab meanwhile. A tile's least width is by all
  its tabs, so tapping a tab never folds the others. The keyboard isn't a turn. A tile added before the
  window has its size fits when it does.
- **Only a held tab lifts** (still 0.15 s, then a move before the menu's half second), in every strip. ×
  closes only for a touch that stayed put, and not within 0.4 s of its tab coming in front.

Proven by `IPadRepairTests` (five failed on main first), `TabDragUITests`, `SermonScrollUITests`, the
source guards `test_the_ipads_sermon_scroll_is_a_tab_never_a_cover` and
`test_the_ipads_sidebar_never_moves_the_tabs`. The speed half is
[its incident](../reliability/ipad-handwriting-reads-piled-up-2026-11-02.md). What would change it: a real
finger finding the hold's window wrong (not checked on the iPad).
