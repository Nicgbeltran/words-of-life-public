# 179. A held tab rides in its strip and settles where it's let go (2026-11-01)

Status: Implemented. Area: Look, layout and first use.
Lane: [Tab drag](../lanes/tab-drag.md). Amends [118](0118-tabs-in-tiles-moved-anywhere-and-layouts-no-row-above-the-ta.md)'s Moving paragraph and lane Tab drop zones.

The author, 2026-11-01: "add as a lane the functionality to be able to drag and drop for tabs.
Meaning: I hold the tab and then I can drag it into place, moving it and it showing me where it
would go."

What moves is the tab itself. While the pointer or finger is over any tile's strip (its band, held
the drop place's slack below it), the tab's own face (`TabFaceLook`, the strip's drawing) rides in
that strip's row at the pointer, less where it was held, kept inside the strip. Its own place
closes up at once, and the other tabs slide aside live (120 ms) to open a room the face's width
where it would land. That place is the slot nearest the face's leading edge, so a neighbour gives
way after half a tab of travel (it took a whole tab before, its own place counted). Off the strips
(over a page, a tile's edge, the window's side) the face lifts out and follows the pointer, a little
raised, with the drop zones as before (on the iPad 20 points above the finger); between the two it
moves in 120 ms. Let go over a strip, the face slides into its slot (150 ms) and then the move is
made, with the slides reset in the same transaction and no animation, so nothing jumps. Escape (the
Mac), letting go on its own place, or letting go off the tiles slides it home and saves nothing.
Reduce Motion: no slides. The Bibles moving with a Bible's tab leave the row too, and the face
counts them ("+1"). Drop zones, a new tile at a tile's edge or along the window's side, and a work
dragged out of the window to a window of its own are unchanged: one gesture.

On the Mac the drag is still a system drag session begun on the press (decision 118), now begun
with a clear image: over this window's tiles the app draws the face. Off them (the sidebar, outside
the window, another Words of Life window) the session's image becomes the tab's picture, drawn from
`TabFaceLook`, which retires the hand-drawn pill image; back over the tiles it is clear again.

On the iPad, in a strip that scrolls (most strips with three tiles), a pan that begins after the
finger has been still about 0.25 s lifts the tab whichever way it then moves, and the strip's own
scroll is cancelled; a quick swipe still scrolls and a pull down still lifts. Nothing lifts until the
finger moves; held still past half a second it is the tab menu, its only way on the iPad. In a
strip that fits any move lifts, as before.

As a lift begins on the iPad, all else that finger was feeding gives way (the tap, the ×, the menu's
press, the strip's scroll), so a drag never also selects, closes or opens the menu.

Where a tab is, for a drop and for a press on the Mac, is worked out from what its strip draws (the
scroll view's frame, its offset and the widths, `StripRoom.faces`), never measured inside the scroll
view: there a lone tab kept a place from an earlier layout, and a tab dropped on its left half landed
after it.

Retired: the iPad's floating pill under the finger, the faint 35% copy left in the strip, reading a
strip's place from the pointer with the tab's own place counted, the jump on letting go, and the
Mac's hand-drawn drag image. Cut for later (the task tracker): the strip scrolling while the face is
held at its end. One `Tiles.move` when the tab is let go, as before; nothing else is written, and
the study isn't touched. `Tiles.travel` (Model/TileDrop.swift) is the one answer the view and the
tests ask. Verified in [the lane record](../verification/2026-11-01-lane-tab-drag.md).
