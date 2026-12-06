# 183. The launch's first frame comes first (2026-11-03)

Status: In force. Area: Look, layout and first use.

The author: "it also takes SO LONG to open, all on a black screen. Fix that." Lane fast-launch; incident
docs/reliability/slow-launch-on-black-2026-11-03.md; record docs/verification/fast-launch.md.

- **The launch screen is the app's:** Parchment (light and dark, as the device is set: a launch screen can't read the Aa) and the mark. The Mac has none.
- **Nothing runs before the first frame that the first window doesn't draw.** `holdLaunch` holds the lifecycle pass, the prayer surface, the shared notes, the glosses, the Mac's archive and the move of handwriting until `FirstFrame` has seen the run loop go to wait; a launch with no window ends it after 5 s.
- **The first chapter takes the verses handwriting names from what the last launch read,** and checks after the first frame: not at all when no writing has been added or taken off, otherwise note by note with a breath between. A mention that came out different arrives then, and only then does the page change.
- **The daily backup waits for a quiet moment, not for a thread.** Its snapshot stays on the main actor, because everything it reads is `@MainActor`. It starts on leaving the app or quitting the Mac, after 20 s without a touch, after 30 minutes if he's writing, after 2 hours whatever he's doing, and at once with no copy in 36 hours. What a backup holds is unchanged.
- **Proofs that a moved piece is whole are kept beside the store,** as derived data: uid, byte count, root. Accepted: damage to a proved piece's bytes at the very same length goes unnoticed where a rebuild would have caught it.

A snapshot that could leave the main actor would replace the backup's waiting. Tests: `FastLaunchSourceTests`, `LaunchHoldTests`.
