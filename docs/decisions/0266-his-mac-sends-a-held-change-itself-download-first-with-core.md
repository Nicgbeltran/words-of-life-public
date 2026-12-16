# 266. His Mac sends a held change itself, download first, with Core Data's private requests (2026-12-13)

Status: In force. Area: Foundations: storage, sync and safety. Follows decisions 3 and 56.

Testers: none (his Mac only; the public edition has none of it)

Trial: none (nothing he turns on or chooses; the app's log says each time it asked)

The author, 2026-12-13: "fix the sync delay so it sends right away". Lane sync-now (docs/lanes/sync-now.md).
macOS can count a cancelled send job as running and refuse every one after it until the app is in front; a
change waited 50 minutes that day.

**What was decided.** On the Mac, in his edition, a change not sent 3 s after the last save is sent by running
Core Data's own download and then its own send (`SyncNudge`), and its iCloud requests are never low priority
(`SyncPriority`). Never a send without a download that worked just before it: a send carries the whole record.

**What was not chosen.** Bringing the app forward or reopening it when a change is held (the task tracker does, when it
is idle): it takes his screen or closes what he has open. Writing the records to CloudKit ourselves: a second
idea of what has been sent. Waiting for Apple: no date, and nothing tells him it happened.

**What it costs.** Both use private names, so a macOS update can drop them. Each is looked up and checked
first; without them sync is as it was, with a line in the log, and `SyncNudgeTests` and `SyncPriorityTests` fail.
They stay out of iOS and the public edition's Release build (`tests/test_sync_now.py`).

**What would change it.** A public way in SwiftData to ask for a sync, or a macOS that no longer leaks the job.
Proof: docs/reliability/a-change-waited-behind-a-send-job-that-never-ended-2026-12-13.md.
