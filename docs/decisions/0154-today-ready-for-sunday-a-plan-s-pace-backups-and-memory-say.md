# 154. Today, Ready for Sunday, a plan's pace, backups and Memory say what they mean (2026-10-29)

Status: In force. Area: Look, layout and first use. Lane: docs/lanes/daily-plain.md. Amends 115 (Ready
for Sunday) and the Today page's plans. Tests: DailyPlainTests, AcrossDevicesTests, MemoryPracticeTests,
DailyPlainUITests, the Bible map's source guard.

The author, 2026-10-29, marking all 91 remaining next-wave items Build: "I want this done asap,
organize all parallel needed for it". Items W1-41, W1-22, W1-42, W1-53 and W1-40, reviewed before code
and on the branch by Claude reviewers (ux-integrator, data-safety-reviewer). No new names, no model,
op or schema change.

- **Today (W1-41).** The Bible map's cells and its year line are worked out once per change of the
  study (`Daily.mapSummary`, in a task on the main actor), so its body no longer fetches every note,
  attachment and mark on each redraw (a source guard). "N of 1,189 chapters read, all time"; under
  the plans, "Today’s readings start fresh at midnight." The chips scrolling a card under the
  iPhone's title did not reproduce on main's build and was not patched; a UI test keeps watch.
  **Corrected 2026-11-02:** that test only asked that the card sit below the bar, which holds when
  nothing moves. Rechecked on 0.128.0 (iPhone 17 Pro, iOS 27) it did reproduce, as two faults: Today
  opened with the chips under the bar, where a tap went to the bar, and Pray and Review left the page
  where it was. Read's section now holds the chips, the page waits for its width, and on iOS a chip
  goes to its section's measured top (docs/verification/2026-11-02-iphone-leftovers.md).
- **Ready for Sunday by job (W1-22).** On the iPad and iPhone the library stays one line while every
  file is here; when something is missing or waiting it is a line per study job (cross references,
  word study, commentaries and translations, people and places, books and sermons…), each here, on
  its way or a new version ready after a reopen. Search by meaning says it came from the Mac with its
  model. A Bible audio line counts the chapters kept on this device and opens Audio on this device….
- **A plan's pace (W1-42).** Add 30 days is offered on any unfinished books plan and first shows the
  chapters left, a day and the last day, now and with 30 more days, from the same rule `changePlan`
  uses (`Daily.extendedEnd`, so an overdue plan restarts from yesterday). It only moves the last day;
  nothing is marked read.
- **Backups and import (W1-53).** A Backups line says the last daily backup on this device, "today"
  only when today's copy is there, Checking… before the first check, what is kept (the 30 newest and
  one a month for 12 months), and that iCloud syncs while a backup is a copy kept here (only when
  sync is on); a test or stray copy says it keeps none. The Prayer strip's save-and-sync details use
  the same words. Export study's tooltip says what its file is. The import review names study
  objects ("Reading plans", "Notes on books"), the archive's key as the tooltip.
- **Memory (W1-40).** "Next review in 5 days", not a raw date; with nothing due a line says when the
  next review is; adding a verse says its first review is today and then it comes back as he grades
  it. Five verses at a time stays (D10).
