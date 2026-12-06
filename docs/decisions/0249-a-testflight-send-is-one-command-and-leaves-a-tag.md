# 249. A TestFlight send is one command, checked first, and leaves a tag on the sent commit (2026-12-05)

Status: In force. Area: Look, layout and first use. Lane testflight-send (docs/lanes/testflight-send.md). Tools only, no app
version. Tests: `tests/test_testflight_send.py`. Testers: none (tools only; nothing a tester sees).

The author, 2026-12-05: "What needs to be built so this pipeline can be hyper efficient for all future app additions", then
"build it all". Three lines are cut from one trunk: his own build (`release.sh`), TestFlight (`testflight.sh`) and the open
source copy. Until that day nothing recorded which commit a TestFlight build was made from (0.165.0 (229) had to be worked
out a week later from its build number's time), What to Test was written by hand, and the script built whatever checkout it
was run in.

**Decision.**

- **A send is checked before anything builds.** `testflight.sh` refuses unless the checkout is main as it is on GitHub,
  nothing is uncommitted in what the apps and their text are built from (`scripts/public_library.py` and
  `scripts/bsb_chapters.py` included), and a build that passed the gate was made from those files. `--anyway "<why>"` passes
  the others and keeps the checks it passed and the why in the tag. It never passes the kinds-of-record check (Production's
  iCloud schema is permanent) or uncommitted changes on an upload.
- **Every upload leaves a pushed tag**, `testflight-<version>-b<build>`, on the commit read once, right after the checks. A
  landing during the build can't move it. A half send (iOS up, the Mac failed) prints the line that records what went up.
- **The tag is the record.** `docs/testflight-sent.tsv` holds only the one send from before the tags, marked as inferred.
- **"How far behind" is a number.** `testflight.sh --status` (one door) says the last build sent, how many landings main is
  ahead and how many changed the apps, new kinds of record that need the public iCloud schema deployed first, and the days
  until the sent build expires.
- **What to Test is written from the decisions landed since the last send**, capped at 4,000 characters, with tools-only and
  his-build-only decisions, private names and file names left out. A decision may carry a `Testers:` line (the convention is
  in this folder's README); `Testers: none` leaves it out.
- **A send reaches other people, so it runs only on the author's yes for that send.** An agent never runs it for real.
- **No App Store Connect key, and no code that would need one.** Uploads stay with Xcode's signed-in account; adding the
  build to the testers' group stays a person's click, and the script ends by listing those clicks.

**What this gives up.** Nothing he uses. The Python suite gains 34 tests (about 36 s). A real send with the new script has
not been made: the first one is the proof.
