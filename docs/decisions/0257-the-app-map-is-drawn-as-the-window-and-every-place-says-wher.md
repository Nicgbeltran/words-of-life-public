# 257. The app map is drawn as the window, and every place says where it sits and how you reach it (2026-12-05)

Status: In force. Area: Look, layout and first use. Lane map-window (docs/lanes/map-window.md). Tools only, no app version.
Numbered 257 because 245 to 256 were claimed by lanes waiting to land.
Amends decision 243 (the page's three levels, and `parent`). Tests: `tests/test_app_map.py`, `tests/test_app_map_sits.py`.

The author, 2026-12-05, after the map-levels page (decision 243): "I don't actually understand at all right now what tabs are,
where in the app, and how they all connect." He asked for a second, critical reviewer, read its prototype and said: "I like
the proposal I would want you to implement it." The reviewer's counts: no picture of the window anywhere on the page, Today
to a word study took 4 clicks, 2 searches and about 75 link lines, and nothing in the data said where a place sits (`parent`
meant both "drawn inside" and "opened from").

**Decision.**

- **Every place says where it sits on each device** (`sits`): a window, a part of the window that is always there, a menu
  of the menu bar, a main tab, a tab, a column tab, one of the Notes tab's views, a part of a page, something over a page,
  a page pushed over a tab (iPhone), the box beside the app (iPad), or outside the app. `inside` names the place or places
  it is drawn in. `parent` is retired and the check refuses it.
- **Each claim was read from the code**, with a quote: `docs/lanes/map-window-evidence.json`. The code's own lists (the
  sidebar's rows, the kinds of tab, the iPhone's bottom bar) are in the map under `code` and compared with the Swift on
  every run of the Python suite.
- **The shortest way between two places is worked out, not written**: `python3 scripts/app_map.py route <from> <to>
  [--on mac|ipad|iphone]`. A way counts its links, then the links that aren't a place's own control or a row, then the
  places passed. What is always there costs nothing to reach. A control that is there only sometimes (`onlyWhen` on its
  link) is on a way only when there is no other, and says so. The iPad's menu bar needs a keyboard, so no way leans on it
  there. Every place can be reached on every device it is on; the check fails otherwise.
- **`python3 scripts/app_map.py find <words>`** finds places by their names, purposes and the words he would use
  (`words`), so "advent" finds the Study board and "whiteboard" the drawing box.
- **The page draws the window** for the Mac, the iPad or the iPhone from the data, opens a place as a short flow (where it
  sits, how you get there from where you are, what it leads to), and lists the areas plainly below. It compares its own
  routes with the script's each time it loads.
- **A lane that adds a place gives it `sits` and `inside`** (and a link in) in the landing that adds it; the check names
  what is missing.

**What this gives up.** The three levels as the page's whole shape (the areas are a plain list under the window now). A view
of the Notes tab counts as there once the Notes tab is open; which view is showing isn't modelled. The drawn windows are
pictures of the map, not screenshots: nothing compares them with the gate's pictures yet.

**Not decided here.** Places for the files still under `unplaced`. "Where am I?" inside the app. The page in the Olive
colours (after that lane lands). The open-source line. The name of the iPhone's reading tab (Reader, his word, from the same day's train): the map
and the page take it from the map's `code` list, and a test compares that with `PhoneRoot.swift`'s own title.

What would change it: places landing without `sits`, a route the app doesn't have, or the author still not finding his way.
