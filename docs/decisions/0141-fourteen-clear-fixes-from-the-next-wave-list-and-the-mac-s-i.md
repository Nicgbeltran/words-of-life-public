# 141. Fourteen clear fixes from the next-wave list, and the Mac's ink relayout crash (2026-10-28)

Status: In force. Area: Foundations: storage, sync and safety. Lanes: docs/lanes/safety.md,
tabs-fixes.md, reader-fixes.md, ni-fixes.md, ink-relayout.md (built 2026-10-22 on main 1f4b94ac
and 2ff1454a, merged as claude/fix15, re-integrated onto 0.110.0 as claude/fix16). Shipped in
0.111.0. Amends 111 (nothing deleted for good: pruning of earlier page writing retired ahead of
N2), 118 and 134 (tiles and their strips), 95 (the note's page) and 125 (Store.isScratch).

The author, 2026-10-22, after the next-wave research (the ranked list,
(link withheld)): "get all 14 clear fixes 100% done" — the 14
items that were bugs confirmed in the code with no contract or design call. A fifteenth, the Mac's
ink relayout crash, was found while building them and added because the release would otherwise
ship a known crash. Every lane was reviewed before code and on its branch by Claude reviewers
(ux-integrator and data-safety-reviewer; Codex was out, and the author chose Claude for everything).

- **A QA launch never opens the real study (W1-02).** StoreStartup refuses, before storage opens,
  a Release build given `WOL_STORE_DIR`, a Mac copy that isn't the installed app and has no Debug
  scratch store, and a scratch store that is (or links to) the study's own folder. A refused launch
  runs on a temporary study with sync off and says why. The `WOL_` prefix is no longer QA intent.
  Handwriting calibration follows the store the launch opens. The installed app never refuses.
- **Tabs and layouts tell the truth (W1-24, W1-23).** Move to a New Tile is shown disabled, with
  its reason, where the tile solver would refuse it. Two Books Side by Side puts the Library in
  once. Manage Layouts lands on Ready for Sunday's Layouts in the window that asked. A starting
  point or saved layout keeps the tabs it doesn't hold, behind its first reading tile, and says
  where. Undo Close Tab puts a tab back in its tile at its place; a closed work stays closed after
  a relaunch. (W1-05's tab widths were dropped at re-integration: decision 134's tidy strips do it.)
- **Reader and library (W1-15, W1-20, W1-86, W1-39).** Search, the Library's passage and
  inside-the-books lookups, Journeys and Ask my notes look up on a worker after a pause, keeping the
  last answer. The UBS Bible Routes cover opens a Journeys page (179 routes). Start a study takes
  the NASB95 verses selected or the chapter shown, or the sermon whose page is being written. The
  Memory field changes focus on the next turn, never inside a view update.
- **Notes and ink (W1-01, W1-35, W1-82, W1-03, W1-77, W1-16).** Every earlier page-writing version
  is kept and exported (`pruneEarlier` and `earlierKept` are gone; old builds still prune until
  every device updates, so this ships to the Mac, iPad and iPhone together; versions already pruned
  can't come back). Continued drafts aren't offered again (an uncapped consumed list, migrated).
  The note's page lists its own passage as one entry, which is home to a section starting at its
  first verse. A new typed note takes the first key (never Write by hand or a sermon page). The
  verse at the top stays put when text above it grows, after a Go to as well: on the iPhone the
  jump far down had laid out new lines, and UITextView put back its old offset (John 3:14 went
  back to 3:6), so the whole text is laid out before the verse goes back. Each highlight style is named as the page
  draws it; Small caps and All caps also colour the words.
- **The Mac's ink relayout crash.** A fresh Mac reader whose first update carried ink laid out the
  chapter one glyph per line and re-entered `ScriptureInkLayer.relayout` until the stack
  overflowed (since at least 0.101.0). `relayout` now refuses to re-enter and reruns once on the
  next turn, and no ink is placed while the text is narrower than 2 em.

Proof: each fix's test failed on the old code first (named in the lane files). Mac logic suite
2027 pass / 0 fail on the merged branch; source guards 66; Python 747. UI classes on iPad and
iPhone simulators match or beat main; the full UI suites on iPhone and iPad (2026-10-23, claude/
fix14 vs the 2026-10-21 baseline and main) found no new failure. Re-tours of 0.110.0 + these fixes
on a fresh iPhone and iPad (2026-10-28) found one miss of our own, the hold after a Go to on the
iPhone (fixed, shown failing first by hand: ReadingPlaceUITests' new iPhone test doesn't bring the
miss about and passes on the old code too); their other findings are on main as well (logged).
Existing tests changed: the
pruning tests (decision 111), FacingPage own-verse tests (W1-82), StoreStartupTests' WOL_ key case
(W1-02), the ten-tab strip test (decision 134 and W1-24), two iPhone skips for iPad-only checks
(decision 117).

What would change it: N2's append-only pieces replace "keep every whole version" (growth measured
in ni-fixes.md: +48 KB a version for a full section).
