# 175. Each stretch of a sermon's writing plays from its moment (2026-11-01)

Status: Implemented on the listening-moment-2 branch. Area: Sermons he heard.
Lane: [W2-10](../lanes/listening-moment.md), part 2 (after N4). Approved names and picks: the author, 2026-10-29.
Builds on [168](0168-the-listening-moment-keeps-a-recording-and-immutable-playing.md) (part 1) and N4's scroll.

Once a sermon has a current recording, each stretch of writing on the scroll shows a small ▶︎ with
its time ("12:34") in a row of its own above the stretch's head (its printed passage, or its first
writing for the opening stretch). While there is a recording every stretch keeps its row, empty
until it has a moment, so a stretch's first writing never moves the scroll under the pen. The row
is not a block: no stroke begins there, so a tap only plays and the Pencil never writes on it. The
▶︎ beside a sermon mark is one of the writing layer's controls, so it takes the tap (the Pencil too)
rather than letting ink through. On the Bible page, each sermon mark (one per sermon, verse
and stretch) has the same ▶︎ beside it; the mark itself still opens the scroll there. On the Mac,
right-clicking a stretch on the scroll, its ▶︎, or a sermon mark offers **Listen from 12:34**. No
long press anywhere (the iPad's finger menu and lasso keep it). With no recording, a removed one, or
no moment, nothing is offered.

A stretch's moment is part 1's `ListeningMoments` rule at the stretch's first writing (its leaf
pages, continuation and kept-aside pages, and ink on its printed words; never the drop itself, a
typed verse): the playing position if the app was playing the recording then, else that writing
time minus N4's start plus Starts at. N4's start counts only when `startedAt` is set and no writing
is more than five minutes older than it; then it is the earlier of the two (two devices opening the
scroll at once). A sermon from before N4 gets moments only from playing spans, never from its
creation date or a migrated page's date: opening its scroll later sets `startedAt` then, after its
old writing, so that start is refused. A moved page's marker (no elements) is no one's writing. A
moment past the recording's length is dropped once the player has loaded it (on the scroll and the
marks alike), and Listen refuses a moment past it; before that the length is unknown.
`StudyActions.listeningStretches(_:length:)` returns each stretch's moment and maps every page uid
to its stretch, so a sermon mark's page and the scroll agree. Reading never writes the study.

One way to listen: `AppModel.listenToSermon(_:from:)` serves the sermon page's Listen (from Starts
at), each ▶︎ and Listen from 12:34. Audio and vault mp3 recordings play in the shared audio bar
through part 1's player (spans, seek generations and Play's audio-session setup unchanged); a
YouTube recording opens at that second in YouTube.

Screens and rules only: no model attribute, no model, no migration, no archive change and no
ClaudeOps op (nothing here changes the study). Moments are worked out in the app only, by one rule;
`wol sermon` keeps showing the recording, not moments. Verified in
[the lane record](../verification/2026-11-01-lane-listening-moment-part-2.md).
