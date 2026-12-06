# 168. The listening moment keeps a recording and immutable playing spans (2026-10-30)

Status: Implemented on the listening-moment branch. Area: Sermons he heard.
Lane: [W2-10](../lanes/listening-moment.md), part 1. Approved names and picks: the author, 2026-10-29.

A recording is an address and Starts at, separate from the church's stored outline. Mac and iPad
confirm a same-day Example Chapel or YouTube suggestion from VaultData, or Paste link; iPhone reads and
plays. The existing audio bar streams audio addresses, displays the sermon title and position,
and keeps Option-Space. YouTube opens its own address at `t=`; it never enters AVPlayer. The vault
is read only, and no recording download is kept in the study.

`SermonRecording` stores the complete choice atomically in `choiceJSON`. The newest updatedAt,
then lowest uid wins, including tombstones, before deciding whether it is live. Equal-date copies
of the same uid use removal first, then the whole choice, creation date, removal date and session;
no device-local persistentModelID is a tie-break. Remove Recording and Restore retain the choice.
Starts at must be finite and nonnegative.

`ListeningSpan` contains immutable start and end edges. An end names its start; stop callbacks are
idempotent. Pausing, ending, replacing sources, backgrounding, seeking and speed changes close a
span. A seek or speed change resumes with a new start at the new position/rate. A crashed open
span runs only through the last writing, and no later than the next start on that device across
all recordings and sermons. `listeningMomentEdges()` supplies the complete value-only input.

Playback holds source values and UIDs, with weak access to its original context and container.
Each span write re-fetches synchronously while that container is alive; a late callback after
study retirement skips the write before resolving a context. Retire access before erasing stores;
an erased container cannot be reused, and a replacement study gets a new container. A restored
start with the same UID is a different local span incarnation; a missing start cannot restart a
span on a seek or speed change. Pending seeks and observers check their source generation before delivery.
Listen and the Source menu select the sermon synchronously before displaying the bar; only the
seek waits. Initial positioning and later skip/scrub seeks share one generation; obsolete
completions change no state. A queued chapter preload rechecks the selected source before it runs.
Successful replacement seeks resume through Play, including iPhone's playback audio-session
setup, so an initial seek superseded by Skip or Scrub also plays in Silent Mode.
Both sources keep More › Sleep Timer; chapter downloads and follow/continue controls stay with
chapter audio. The end-of-source timer status uses the selected source title.
The leaf migration worker uses the same weak access and re-fetch rule, with value-only replay
inputs across waits; its cache verifies its weak container owner and hashes the complete input.
No persisted attribute or archive format changes for this lifetime repair.

Clarification of the pitched table: the mutable setting keeps uid `recording/<sessionUID>`, while
`ListeningSpan.recordingUID` is that uid plus a SHA-256 of the chosen kind/link/vaultDocument.
Starts at is excluded. This prevents A's old spans applying to replacement B, preserves playing
positions when Starts at is nudged, and allows A's moments again if A is reselected. No extra
model field or relationship is needed.

The pure `ListeningMoments` rule uses a playing position first; otherwise an explicitly supplied
sermon start plus Starts at. It drops negative/nonfinite positions and those past a known length.
It takes writing dates only. `SermonClock` is retired. N4's start is nil in this part; creation time
of the sermon is never substituted. Part 2 adds N4 start-time moments, scroll/leaf ▶︎ times and the
Mac's Listen from 12:34 menu item.

Both models join StudySchema. `SermonSession.startedAt: Date? = nil` is reserved in part 1
for N4, remains unset here, and is exported/imported as `started_at`. Additive import fills a
missing start only and retains a start already here. The existing piece/session/page/time and leaf
attributes plus these recording/span attributes cover part 2; it requires no schema change. The existing Store schema-fingerprint backup runs before opening
the changed schema; no existing writing is moved and no new content migration is needed. Archive
sections `sermon_recordings` and `listening_spans` keep one whole winner per uid, including removals.
Alongside readable ISO dates, reference-epoch doubles preserve exact Date ordering (including
submillisecond removals). Native import uses the same rule, validates before mutation, and keeps immutable rows. Verified
restore knows both sections; the web restore ignores them. Native CLI sidecars keep them for
`wol sermon <id>` and MCP my_sermons. The import review uses the same row winner as import
and says when a recording will replace the local choice or be removed. The preview also says when
an absent sermon start time will be adopted, while retaining local writing and any start time
already present. Vault index format 6 rebuilds older indexes so an unchanged video_id-only note
also supplies its YouTube address. `sermonRecording` ops set, nudge, remove and restore through
StudyActions; none deletes.

Proof: ListeningMomentTests (clock, rates, crash, bounds, source identity, lifecycle, schema backup,
round trip and import winner, delayed player completion and span stop after container release,
reset/replacement rejection), LeafMigrationTests (delayed replay after container release and
cache ownership/content), VaultDataTests (same-day suggestions/first shared passage),
ClaudeOpsTests, StudyExportTests; ListeningMomentUITests in the release gate; Python
`test_listening_recordings.py`, `test_native_export.py`.

Validation: see docs/verification/.
