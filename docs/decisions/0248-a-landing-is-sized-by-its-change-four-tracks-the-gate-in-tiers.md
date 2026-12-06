# 248. A landing is sized by its change: four tracks, the gate in tiers, and the rest after the push (2026-12-05)

Status: In force. Area: Look, layout and first use. Amends 240. Lane fast-lane (docs/lanes/fast-lane.md). Tools only, no app
version. Tests: `tests/test_ask_track.py`, `tests/test_land_flow.py`, `tests/test_gate_tools.py` (FullStepVerdictTests).

The author, 2026-12-05: "What needs to be built so this pipeline can be hyper efficient for all future app additions, taking into
account the different sizes of asks like … add book, or journal", then "build it all". Until that day every landing waited in
one queue and every change to the apps ran the whole gate: of the last 80 landings, 52 changed nothing the apps are built
from, and each waited behind whatever gate was running (about 100 minutes on the busy Mac).

**Decision.**

- **A change's size is read from its files**, by `scripts/ask_track.py`, never taken from what the session calls it. Four
  tracks: **light** (nothing the apps are built from), **quick** (app code that is neither a screen nor his data), **standard**
  (something he sees), **deep** (what he wrote, drew, marked or prayed, or how it is kept).
- **Deep is wide on purpose.** The study's one door, `AppModel`, the models and the store, the archive, exports, imports,
  sync, Claude's ops, handwriting and the Pen wherever their code sits, sermon handwriting, notes, drafts, highlights, prayer,
  clippings, the widgets and share extensions, entitlements, the project file; any file with an `@Model` class; any file whose
  code opens or writes the store; a deleted screen; the gate's script changed beside app code. A test fails when a pattern
  matches no file.
- **The gate has three tiers.** Smoke: every build, the Mac logic suite, 17 iPad items that write and keep his handwriting.
  Area: smoke plus the UI classes `docs/code-map.md` lists for the changed files, and any UI test the change touched. Full:
  everything, as before. Quick lands at smoke (area when the code map lists classes for its files), standard at area, deep at
  full. A screen file with no code-map row naming a test the gate runs is gated in full.
- **`land.sh` picks the tier.** It runs main's sorter and reads main's gate queue, so a branch can't sort itself. `--track`
  raises a track and never lowers it. Anything the sorter can't read is gated in full.
- **Light landings have their own queue.** They don't wait behind a gate. A landing that was gating meanwhile lands again on
  the new main with its gated build carried over, holding light landings back for that retry.
- **The rest of the gate runs after the push** (the full step) for a build gated below full, by the build's own tier. One line
  in `.local/gate/full.tsv`: PASSED, FAILED or NOT MEASURED. The next landing that builds stops it; a failure it had already
  seen is kept. `release.sh` refuses a build on or after a FAILED one until the fix lands, `land.sh --full` passes on main, or
  the author accepts it (`--full-accepted "<why>"`). After six landings in a row whose step never ran to the end, the next
  landing is gated in full itself.
- **The public app is compiled in every gate run**, both targets, unsigned. Until now only `testflight.sh` built it.

**What this gives up.** A quick or standard change reaches main after part of the gate: main can hold a regression outside
his data until the full step, the next deep landing or `land.sh --full` finds it, and a release made straight after such a
landing goes out before the rest has run (it says so). The Mac stays busy after every quick or standard landing. A file that
only sets fields and leaves the save to `AppModel`, under a name the deep list doesn't know, sorts below deep: the session
raises it with `--track deep`.

**Not decided here.** The loss list and changed-tests checks of the 2026-12-02 process (step 4). Rows in the code map for the
65 screen files that have none (each gates in full until it has one). The 40-odd UI classes the code map names that no tier of
the gate queues.

What would change it: a regression in what he wrote or drew reaching main through the smoke or area tier (the file goes on the
deep list and the tier is looked at again); the full step almost never finishing (the six-landing rule gets shorter, or the
step moves to a nightly run, which is the author's to install); most app landings still gating in full after a month (the tiers
are then only cost, and the light queue is the part to keep).
