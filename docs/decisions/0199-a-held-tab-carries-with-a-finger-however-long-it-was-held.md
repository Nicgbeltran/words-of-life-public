# 199. A held tab carries with a finger, however long it was held (2026-11-09)

Status: In force. Area: Tiles and tabs. Amends 179 and 181 (only a held tab lifts, and a move after half a second lifted nothing).
Lane tab-hold-drag (docs/lanes/tab-hold-drag.md). Shipped in 0.156.0. Tests: TabDragUITests, TilesSlimUITests (the strip's band),
TileDropUITests.

The author, 2026-11-09: "right now, I cannot with my finger, hold a tab and simply drag and drop it to wherever I want to see the tab on my ipad
screen." The tab's lift gave up at half a second, when the system's menu took the touch; he holds longer than that. He tried the board's
prototype and said "Build both".

- **The hold has no time limit.** A finger still on a tab for 0.15 s raises it in place, and the first move carries it to any drop place the
  tiles already have (another strip, a page, a tile's edge).
- **A slow tap stays a tap**, on the tab or its ×, when the finger lets go before half a second.
- **Half a second still shows the tab's menu**, and it stays when the finger lets go. Moving closes it and carries the tab. It is drawn in the
  tiles' own layer (`TabMenuCard`) from the same rows as the system menu (`TabMenuItems`), so there is one list of what a tab can do. It closes
  on a choice and whenever the tiles change.
- **`.contextMenu` stays** for a pointer's right-click and VoiceOver; the hold cancels its press for a finger. The Mac's dragging is unchanged.
- **Only one tab rises at a time.** A tab can't be left raised: the hold's timers stop on every way a touch can end.
- **In a slim window** the drop bands and the raised outline use the 38-tall strip (decision 196).

Not seen when it shipped: a real finger on a real iPad, two fingers on two tabs, a compact one-tile window. A resting palm on a lower tile's strip can
carry a tab. What would change it: a palm or thumb moving tabs by accident on the real iPad.
