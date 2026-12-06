# 243. The app map is read in three levels, one place at a time, and held to the code (2026-12-05)

Status: In force, amended by decision 257 (the page is the drawn window; `parent` gave way to `sits` and `inside`). Area: Look, layout and first use. Lane map-levels (docs/lanes/map-levels.md). Tools only, no app version.
Tests: `tests/test_app_map.py`.

The author, 2026-12-05: "I don't actually understand at all right now what tabs are, where in the app, and how they all connect.
I want to be able to see that really cleanly, and for you as an agent to be able to understand that really cleanly and work on
things." The map held 192 places and drew them all at once. Nothing compared it with the code: 65 of the 244 screen files were
on no place, and 21 of the 52 view files added since 2026-10-30 had landed without one.

**Decision.**

- **The page shows three levels**: the eight areas, the chosen area's places by kind, the chosen place's card. Above them a
  strip says what a window, a tile, a tab, a column tab and a sheet are, and what the iPhone has instead.
- **An agent reads one place, not the file**: `python3 scripts/app_map.py show <place>` (a card as text), `show area:<id>`,
  `touching <file>`, `areas`. One way to read it: no `wol map`, no MCP tool.
- **The map is held to the code.** Every file a place names exists. Every Swift file under `Views/`, `iOS/` and `Mac/` is named
  by a place, or listed under the map's `helpers` with why it has no place of its own, or under `unplaced`.
- **`unplaced` only shrinks.** The test keeps the 51 names as they stood on 2026-12-05 and nothing else may join them, so a new
  screen file gets its place, or its helper line, in the landing that adds it. A count would let one file be swapped for another.
- **A card adds what is worked out, never kept twice**: the decisions its words name, the code map's features that share its
  files (a hub file counts for little) with their tests, and the UI tests whose pictures the gate keeps.
- **A place says which build it is in when it isn't both**: `builds`, his build or the public edition. "Edition" stays the
  Library's word. Open source will be the public edition's source, not a third build.
- **The map's unit is a "place"** in docs and on the page (docs/glossary.md); the file keeps `sections` as its key.

**What this gives up.** The whole app on one board (Find still searches all 192), and a place nested under its parent in the
list (the card names the parent and lists what is inside). The check runs with the Python suite, so a landing that changes
only docs can still hand-edit the map wrong; the next landing with code catches it.

**Not decided here.** Places for the 51 unplaced files (each needs its code read). The pictures on the published page (they
hold the QA study's Scripture, so they stay on the Mac). "Where am I?" in the app. The open-source line itself.

What would change it: screen files still landing without a place, or agents still reading the whole file.
