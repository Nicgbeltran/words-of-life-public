# 166. Earlier versions you can bring back, and the Bible as it was (2026-10-30)

Status: In force. Area: Notes, ink and writing. Lane: docs/lanes/n7-versions-and-dates.md (notes
rewrite lane N7, item W1-59), built on lane N2's writing pieces and mark versions and lane N5's meanings.
Tests: HistoryTests, HistoryActionsTests, BringBackTests, HistoryLegacyRegressionTests,
AcrossDevicesTests, ClaudeOpsTests, HistoryUITests, tests/test_history.py, and the N7 source guards in
tests/test_native_source.py.

The author, 2026-10-29: every pick and the names as pitched (DECISIONS.md entry 11); built by Codex
gpt-6.1-sol at xhigh, driven and tested by the daily worker (entry 12), through four Codex branch
reviews.

- **Earlier Versions…** (↺) only where there are some: beside a note (its revisions, another device's
  head among them, replacing Revision history and `BranchNotice`), in a place's corner (margin section,
  room; N3's leaves join when N3 lands), and in a highlight's or ink group's menu. Each version has
  **Compare** (ink: added writing glows, removed writing ghosts; text: added words marked, removed
  struck through) and **Bring Back**.
- **Bring Back only adds rows.** A note's version comes back as a new revision from the current head;
  a highlight's as a new mark version; a place's moment by N2's restores of removals made since and
  `history-remove` changes for what was added since (standing, restorable, hiding only the ids they
  name). Everything is staged together and saved once, rolled back if the save fails. A place N2 holds
  on its legacy picture, or a place that is itself removed, refuses with the reason and writes nothing.
- **Undo Bring Back** takes the newest Bring Back back, of whatever kind, from one chronological stack:
  moves stay moved, a second Undo on the same note works, and Undo refuses rather than overwrite an
  edit or a synced version that arrived since.
- **Read Fresh** hides everything of his on the Bible's page (bar: Reading fresh · Show My Marks);
  **Show My Bible as in…** shows the page as it stood on a date (bar: Your Bible as in … · Back to
  Now). Both are this window's only, never saved, off after a relaunch, and read only: every action
  that changes the study (in the model, not only the views) asks to go Back to Now first. Sync, import,
  migrations and background saves run ungated in any mode; Claude's ops are refused as a whole before
  any write while a window is in either mode. Writing waiting to be kept is kept before a canvas goes.
- **This Verse's Story** replaces Notes on a verse: everything at a verse, newest first, with New Note
  on Verse N and Attach a Note Here at its top; a tab on the Mac and iPad, a sheet on the iPhone.
- **Claude**: one `bringBack` op (`pageWriting earlier` and `restoreHighlight` kept as aliases);
  `wol history <ref>`, `wol asof <date>` and the MCP reads include attached notes. Nothing is deleted
  for good.
- The history cache keeps one app-wide pair of observers that never make Core Data's posting thread
  wait (a per-container main-queue observer hung the Mac suite; a source guard keeps remote-change
  observers on queue nil).

Would change: N3's leaves joining the place history (N3's erase handling treats `history-remove` as a
removal); a decision to keep earlier states of overwritten fields from before N7 (they show as
unavailable).
