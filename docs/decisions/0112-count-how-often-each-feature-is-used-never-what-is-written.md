# 112. Count how often each feature is used, never what is written (2026-10-17)

Status: Partly superseded by 165 (weekly buckets, Claude operations apart, unused distinguished from not counted); implemented on the schema lane after N2, pending integrator validation. Area: Foundations:
storage, sync and safety.

The author chose this on 2026-10-17 (step 16 of the team setup, docs/verification/2026-10-17-the-team-setup-hooks-guards-map-and-split-logs.md). Without numbers, the
quarterly keep, merge, hide or remove review runs on memory, and nobody knows which of the 69 ways
into writing a note (docs/objects.md) he actually uses.

**What is counted.** How often each feature is used: one row per feature, device and day, such as
"Write by hand · iPad · 2026-10-17 · 6". Never what he wrote, which verse or note, any words, or
anything else from the study's content.

**Where it lives.** A small record in the study, CloudKit-safe like every model, so the Mac's and
the iPad's counts add up in his own iCloud. Nothing leaves it. Claude reads the totals through
`wol`/MCP, so Codex and Claude get usage numbers, never transcripts.

**How.** Counted at a few central places (the study's write actions and Claude's ops, menu
commands, toolbar buttons, sidebar pages), not inside every screen, so the lane doesn't touch
other lanes' files.

**When.** After lane N2 lands: it adds a record type to the study, and N2 migrates the study's
writing; two changes to the study's models in flight at once is what the lane cap avoids.

**What it's for.** The keep, change or remove review of each feature on trial (docs/trials.md, docs/team.md › "On trial"; it took the place of a quarterly review that never ran), the end of each Labs trial
(docs/labs.md), and the cool-down's choice of what to retire. Counts start the day it ships, and a
feature that isn't counted reads as zero, so the review says which features have no count.
